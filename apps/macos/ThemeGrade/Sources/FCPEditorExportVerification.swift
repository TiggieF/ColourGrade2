#if THEMEGRADE_VERIFICATION
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeFCPXML
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum FCPEditorExportVerification {
    private enum SimulatedCrash: Error { case afterRename }

    private struct Recipient {
        let state: ProjectCoordinator
        let library: URL
        let originalBundle: URL?
        let folder: URL
        let source: URL
        let mediaRoots: [URL]
    }

    static func run() -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                let portableAudio = arguments.count == 7 && arguments[6] == "--portable-linked-audio"
                guard (5...6).contains(arguments.count) || portableAudio else {
                    throw ContractError.invalid("Supply a scratch directory, a timecoded Rec.709/PCM fixture, and the reviewed Apple DTD. Optionally add a connected-audio fixture, --rotated-stereo or --drop-frame. Add --portable-linked-audio after a connected-audio fixture to check portable replay.")
                }
                let root = URL(filePath: arguments[2])
                let fixture = URL(filePath: arguments[3])
                let dtdURL = URL(filePath: arguments[4])
                if arguments.count == 6, arguments[5] == "--drop-frame" {
                    try await verifyDropFrame(root: root, fixture: fixture, dtdURL: dtdURL)
                    exit(EXIT_SUCCESS)
                }
                let rotatedStereo = arguments.last == "--rotated-stereo"
                let connectedAudio = (arguments.count == 6 && !rotatedStereo) || portableAudio ? URL(filePath: arguments[5]) : nil
                try await verify(root: root, fixture: fixture, dtdURL: dtdURL, connectedAudio: connectedAudio,
                                 rotatedStereo: rotatedStereo, portableAudio: portableAudio)
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Final Cut return verification failed: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Final Cut verification run loop exited.")
    }

    private static func verify(root: URL, fixture: URL, dtdURL: URL, connectedAudio: URL?,
                               rotatedStereo: Bool, portableAudio: Bool) async throws {
        let folder = root.resolvingSymlinksInPath().standardizedFileURL
        let library = folder.appendingPathComponent("Library")
        let dtd = try FCPXMLDTD(bytes: Data(contentsOf: dtdURL))
        var pictureURL = fixture.resolvingSymlinksInPath().standardizedFileURL
        let originalBundle: URL?
        let audioURL: URL?
        if let connectedAudio {
            let bundle = folder.appendingPathComponent("Verification input.fcpxmld", isDirectory: true)
            let media = bundle.appendingPathComponent("Media", isDirectory: true)
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
            if portableAudio {
                let pictureCopy = media.appendingPathComponent("Camera Original.mov")
                try FileManager.default.copyItem(at: pictureURL, to: pictureCopy)
                pictureURL = pictureCopy
            }
            let local = media.appendingPathComponent(connectedAudio.lastPathComponent)
            try FileManager.default.copyItem(at: connectedAudio, to: local)
            originalBundle = bundle
            audioURL = local.resolvingSymlinksInPath().standardizedFileURL
        } else {
            originalBundle = nil
            audioURL = nil
        }
        let source = try await VideoMedia.inspect(pictureURL)
        let sampleRate = rotatedStereo ? 44_100 : 48_000
        let channels = rotatedStereo ? 2 : 1
        guard source.frameIndex.samples.count == 12, !source.frameIndex.isVariableFrameRate,
              source.frameIndex.samples.first?.duration == (try RationalTime(ticks: 1, timescale: 24)),
              source.audio?.sampleRate == sampleRate, source.audio?.channels == channels,
              !rotatedStereo || source.orientation >= 5 else {
            throw ContractError.invalid("Use a 12-frame, 24 fps fixture with one-hour timecode and the requested orientation and PCM layout.")
        }
        let mediaRoots = [source.url, audioURL].compactMap { $0 }.map { $0.deletingLastPathComponent() }
        func sourceAttribute(_ url: URL) -> String {
            var components = URLComponents()
            components.path = "Media/" + url.lastPathComponent
            let reference = portableAudio ? components.percentEncodedPath : url.absoluteString
            return reference.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let connectedAsset = audioURL.map { url in
            """
            <asset id="r3" duration="1s" hasAudio="1" audioChannels="1" audioRate="48000">
              <media-rep kind="original-media" src="\(sourceAttribute(url))"/>
            </asset>
            """
        } ?? ""
        let connectedClip = audioURL == nil ? "" : """
        <asset-clip ref="r3" lane="-1" offset="172803/48s" start="1/48000s" duration="1/12s" audioRole="music"/>
        """
        let sequenceAudioRate = rotatedStereo ? "44.1k" : "48k"
        let sequenceDuration = rotatedStereo ? "3/8s" : "1/3s"
        let pictureOnly = rotatedStereo ? " srcEnable=\"video\"" : ""
        let secondSourceStart = rotatedStereo ? "86407/24s" : "10801/3s"
        let secondDuration = rotatedStereo ? "5/24s" : "1/6s"
        let originalXML = Data("""
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10"><resources>
          <format id="r1" frameDuration="1/24s" width="\(source.orientedWidth)" height="\(source.orientedHeight)" colorSpace="1-1-1"/>
          <asset id="r2" start="3600s" duration="1/2s" hasVideo="1" format="r1" hasAudio="1" audioSources="1" audioChannels="\(channels)" audioRate="\(sampleRate)">
            <media-rep kind="original-media" src="\(sourceAttribute(source.url))"/>
          </asset>
          \(connectedAsset)
        </resources><project name="Repeated cuts" id="fixture-project" uid="fixture-uid">
        <sequence format="r1" duration="\(sequenceDuration)" tcStart="0s" tcFormat="NDF" audioRate="\(sequenceAudioRate)"><spine>
          <asset-clip ref="r2" start="86401/24s" duration="1/8s" name="Shadows"\(pictureOnly)>
            \(connectedClip)
            <marker start="86401/24s" value="A &lt; B &amp; café"/>
            <keyword start="43201/12s" duration="1/24s" value="High &amp; low"/>
          </asset-clip>
          <gap offset="1/8s" duration="1/24s"/>
          <asset-clip ref="r2" offset="1/6s" start="\(secondSourceStart)" duration="\(secondDuration)" name="Highlights"/>
        </spine></sequence></project></fcpxml>
        """.utf8)
        let input = originalBundle?.appendingPathComponent("Info.fcpxml") ?? folder.appendingPathComponent("Verification input.fcpxml")
        try originalXML.write(to: input, options: .withoutOverwriting)
        let document: FCPXMLDocument
        if portableAudio, let originalBundle {
            document = try FCPXMLPreflight.read(contentsOf: originalBundle, validatingWith: dtd)
        } else {
            document = try FCPXMLPreflight.read(originalXML, authorizedMediaRoots: mediaRoots, validatingWith: dtd)
        }
        let timeline = try await FCPXMLTimelineMapper.map(document)
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Final Cut fixture")
        let project = try state.createProject(name: "Repeated cuts", themeID: theme.id)
        _ = try state.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision, timeline: timeline)
        let pictures = timeline.spine.compactMap(\.picture)
        for (picture, exposure) in zip(pictures, [-1.0, 1.0]) {
            let clip = try state.clip(id: picture.clipInstanceID)
            var recipe = try state.recipe(gradeID: clip.workingGradeID)
            recipe.globalOps.exposureEV = exposure
            _ = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                                            clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: recipe)
        }
        guard let first = pictures.first else { throw ContractError.invalid("The first cut is missing.") }
        let approvedMask = try applyFixtureMask(in: state, clipID: first.clipInstanceID, source: source)
        let delivery: Recipient
        if portableAudio {
            guard let originalBundle, let audioURL else {
                throw ContractError.invalid("The portable case requires an original bundle with connected audio.")
            }
            delivery = try await restorePortableTimeline(state: state, projectID: project.id, source: source,
                                                         audio: audioURL, bundle: originalBundle, root: folder, dtd: dtd)
        } else {
            delivery = Recipient(state: state, library: library, originalBundle: originalBundle, folder: folder,
                                 source: source.url, mediaRoots: mediaRoots)
        }
        let receiver = delivery.state
        let current = try receiver.project(id: project.id)
        if audioURL != nil, !portableAudio {
            let reopened = try await receiver.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd)
            guard case .requiresRelink = reopened.document.assets["r3"]?.originalMedia else {
                throw ContractError.invalid("Archived XML unexpectedly reauthorized original connected audio.")
            }
        }
        let restored = try await receiver.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd,
                                                                 authorizingOriginalBundle: delivery.originalBundle)
        let frozen = try FrozenEditorExport(timeline: restored, project: current, state: receiver,
                                            requestedHandles: RationalTime(ticks: 1, timescale: 12)) { _ in nil }
        guard frozen.dependencyDigests.contains(approvedMask) else {
            throw ContractError.invalid("The Final Cut snapshot did not retain the approved local mask.")
        }
        let target = delivery.folder.appendingPathComponent("Returned timeline.fcpxmld", isDirectory: true)
        let stage = try FCPXMLReturnBundleStage(destination: target)
        defer { try? stage.discard() }
        let writer = try publicationCoordinator(root: delivery.library)
        let job = try writer.beginFCPXMLReturnExport(projectID: project.id, expectedRevision: current.revision,
                                                    plan: frozen.plan, stage: stage, dependencies: frozen.dependencyDigests)
        let renderer = try ColorRenderer()
        let file = try await frozen.render(in: stage, renderer: renderer, validatingWith: dtd)
        do {
            try writer.completeFCPXMLReturnExport(job, bundle: file)
            throw ContractError.invalid("Expected an interruption immediately after publishing the directory.")
        } catch SimulatedCrash.afterRename {}
        guard try receiver.jobState(job) == .running else {
            throw ContractError.invalid("The interrupted writer committed the job prematurely.")
        }
        _ = consume writer
        let reopened = try ProjectCoordinator(root: delivery.library)
        guard try reopened.jobState(job) == .succeeded else {
            throw ContractError.invalid("The verified published bundle did not reconcile on reopen.")
        }
        let returned = try FCPXMLPreflight.read(contentsOf: target, authorizedMediaRoots: delivery.mediaRoots, validatingWith: dtd)
        let mapped = try await FCPXMLTimelineMapper.map(returned)
        let manifest = try CanonicalJSON.decode(FCPXMLReturnManifest.self, from: file.manifest)
        let cuts = manifest.occurrences
        guard cuts.count == 2 else { throw ContractError.invalid("The published return needs two independent cuts.") }
        if rotatedStereo {
            let halfSample = try RationalTime(ticks: 1, timescale: 88_200)
            guard cuts[0].frameCount == 6, cuts[0].linkedAudio == nil, cuts[1].frameCount == 7,
                  let audio = cuts[1].linkedAudio, audio.sampleRate == 44_100, audio.channels == 2,
                  audio.samples == 12_862, audio.startRoundingDisplacement == halfSample,
                  audio.endRoundingDisplacement.ticks == 0 else {
                throw ContractError.invalid("The returned picture-only cut or rounded stereo programme changed.")
            }
        } else if !cuts.allSatisfy({ $0.frameCount == 6 && $0.linkedAudio?.samples == 12_000 }) {
            throw ContractError.invalid("The returned mono cuts did not retain six frames and 12,000 audio samples each.")
        }
        guard mapped.spine.map(\.timelineRange) == timeline.spine.map(\.timelineRange),
              cuts[0].binding.handles.beforeSourceLimited, cuts[1].binding.handles.afterSourceLimited,
              cuts[0].replacementSHA256 != cuts[1].replacementSHA256,
              cuts[0].binding.gradeID != cuts[1].binding.gradeID,
              returned.projectAttributes["uid"] != document.projectAttributes["uid"],
              returned.projectAttributes["id"] != document.projectAttributes["id"],
              returned.sequence.spine.first?.metadata.map(\.value) == ["A < B & café", "High & low"],
              returned.sequence.spine.first?.metadata.map(\.start) == [
                try RationalTime(ticks: 1, timescale: 24), try RationalTime(ticks: 1, timescale: 12)
              ],
              try VideoMedia.sourceIdentity(delivery.source).digest == source.sha256 else {
            throw ContractError.invalid("The published return did not preserve the independent cuts, handle limits or linked audio.")
        }
        if audioURL != nil {
            guard let old = restored.spine.first?.connectedAudio.first, let new = mapped.spine.first?.connectedAudio.first,
                  old.timelineRange == new.timelineRange, old.xmlSourceRange == new.xmlSourceRange,
                  case let .authorizedLocal(_, originalURL) = old.asset.originalMedia,
                  case let .authorizedLocal(_, returnedURL) = new.asset.originalMedia, originalURL == returnedURL,
                  manifest.connectedAudio.count == 1, manifest.connectedAudio.first?.needsRelink == false else {
                throw ContractError.invalid("The connected audio's link, anchor or source trim changed in the returned timeline.")
            }
        }
        let dark = try await firstFrameMean(target.appendingPathComponent(cuts[0].replacementMediaURL.relativePath))
        let bright = try await firstFrameMean(target.appendingPathComponent(cuts[1].replacementMediaURL.relativePath))
        guard bright > dark + 0.1 else {
            throw ContractError.invalid("Decoded replacement pixels do not reflect the separate exposure grades.")
        }
        let firstMovie = target.appendingPathComponent(cuts[0].replacementMediaURL.relativePath)
        let output = try await VideoMedia.inspect(firstMovie)
        let reader = try await VideoMedia.openFrameSource(output, startingAt: output.frameIndex.samples[1].time)
        guard let sample = try reader.frame(), sample.pts == output.frameIndex.samples[1].time else {
            throw ContractError.invalid("The exact locally graded replacement frame could not be decoded.")
        }
        let inside = ((output.orientedHeight / 4) * output.orientedWidth + output.orientedWidth / 4) * 4
        let outside = ((output.orientedHeight * 3 / 4) * output.orientedWidth + output.orientedWidth * 3 / 4) * 4
        let insideMean = sample.rgba[inside..<(inside + 3)].reduce(0, +) / 3
        let outsideMean = sample.rgba[outside..<(outside + 3)].reduce(0, +) / 3
        guard insideMean > outsideMean + 0.08, abs(Double(outsideMean) - dark) < 0.02 else {
            throw ContractError.invalid("The Final Cut replacement did not keep the exact local edit inside its approved mask.")
        }
        if rotatedStereo {
            print("Final Cut return passed: six silent ProRes frames and seven ProRes frames with 12,862 stereo PCM samples.")
        } else {
            print("Final Cut return passed: two independent ProRes cuts, six frames and 12,000 PCM samples each, exact cuts and clipped handles.")
        }
        print("Verified a new project identity and escaped marker/keyword positions." +
              (audioURL == nil ? "" : " Verified the original connected-audio link and timing."))
        print("Decoded encoded-RGB means: dark \(dark), bright \(bright).")
        print("Approved local frame: inside \(insideMean), outside \(outsideMean).")
        print("Recovered a published bundle after interruption between the directory rename and SQLite completion.")
        print(target.path)
    }

    private static func publicationCoordinator(root: URL) throws -> ProjectCoordinator {
        try ProjectCoordinator(root: root) { checkpoint in
            if checkpoint == .afterEditorPublication { throw SimulatedCrash.afterRename }
        }
    }

    private static func restorePortableTimeline(state: ProjectCoordinator, projectID: UUID, source: VideoSource,
                                                audio: URL, bundle: URL, root: URL, dtd: FCPXMLDTD) async throws -> Recipient {
        let projectBundle = root.appendingPathComponent("Portable project.themegrade")
        _ = try state.exportProjectBundle(projectID: projectID, to: projectBundle, mediaPolicy: .includeSources)
        let folder = root.appendingPathComponent("Relocated Recipient", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let relocated = folder.appendingPathComponent("Original material.fcpxmld", isDirectory: true)
        try FileManager.default.moveItem(at: bundle, to: relocated)
        let deliveredProject = folder.appendingPathComponent(projectBundle.lastPathComponent)
        try FileManager.default.moveItem(at: projectBundle, to: deliveredProject)

        let library = folder.appendingPathComponent("Recipient Library", isDirectory: true)
        let recipient = try ProjectCoordinator(root: library)
        let imported = try recipient.importBundle(from: deliveredProject)
        guard imported.projectID == projectID, imported.linkedAssetIDs.isEmpty,
              !FileManager.default.fileExists(atPath: source.url.path) else {
            throw ContractError.invalid("The recipient needs a relocated project with an included picture original.")
        }
        let unauthorized = try await recipient.rehydrateFCPXMLTimeline(projectID: projectID, validatingWith: dtd)
        guard let managed = unauthorized.pictureSources["r2"]?.nativeSource,
              managed.url.pathComponents.starts(with: library.appendingPathComponent("objects").pathComponents),
              managed.url.lastPathComponent == source.sha256, managed.sha256 == source.sha256,
              case let .requiresRelink(reference) = unauthorized.document.assets["r3"]?.originalMedia,
              reference.hasPrefix("Media/") else {
            throw ContractError.invalid("The recipient must resolve its own managed picture and require the original connected audio.")
        }
        try await refuseUnresolvedAudio(unauthorized, state: recipient, projectID: projectID, root: folder, dtd: dtd)

        let decoy = folder.appendingPathComponent("Changed audio.fcpxmld", isDirectory: true)
        try FileManager.default.copyItem(at: relocated, to: decoy)
        let changedAudio = decoy.appendingPathComponent("Media").appendingPathComponent(audio.lastPathComponent)
        var altered = try Data(contentsOf: changedAudio)
        guard let last = altered.indices.last else { throw ContractError.invalid("The connected-audio fixture is empty.") }
        altered[last] ^= 1
        try altered.write(to: changedAudio)
        do {
            _ = try await recipient.rehydrateFCPXMLTimeline(projectID: projectID, validatingWith: dtd, authorizingOriginalBundle: decoy)
            throw ContractError.invalid("The recipient accepted a connected-audio file with changed bytes.")
        } catch PersistenceError.conflict(let detail) where detail.contains("original connected audio") {}
        try recipient.verifyIntegrity()
        print("Portable Final Cut replay used the recipient's managed picture and refused missing authorization and changed connected audio.")
        return Recipient(state: recipient, library: library, originalBundle: relocated, folder: folder, source: managed.url,
                         mediaRoots: [relocated.appendingPathComponent("Media"), managed.url.deletingLastPathComponent()])
    }

    private static func refuseUnresolvedAudio(_ timeline: FCPXMLTimeline, state: ProjectCoordinator, projectID: UUID,
                                              root: URL, dtd: FCPXMLDTD) async throws {
        let frozen = try FrozenEditorExport(timeline: timeline, project: state.project(id: projectID), state: state,
                                            requestedHandles: RationalTime(ticks: 1, timescale: 12)) { _ in nil }
        let stage = try FCPXMLReturnBundleStage(destination: root.appendingPathComponent("Unauthorized.fcpxmld"))
        defer { try? stage.discard() }
        do {
            _ = try await frozen.render(in: stage, renderer: ColorRenderer(), validatingWith: dtd)
            throw ContractError.invalid("The receiver prepared a return without reauthorizing relative connected audio.")
        } catch let diagnostic as FCPXMLDiagnostic where diagnostic.kind == .mediaLocation && diagnostic.detail.contains("relative connected-audio") {}
    }

    private static func verifyDropFrame(root: URL, fixture: URL, dtdURL: URL) async throws {
        let folder = root.resolvingSymlinksInPath().standardizedFileURL
        let source = try await VideoMedia.inspect(fixture.resolvingSymlinksInPath().standardizedFileURL)
        let dtd = try FCPXMLDTD(bytes: Data(contentsOf: dtdURL))
        func pictureTime(_ frame: Int64) throws -> RationalTime {
            try RationalTime(ticks: frame * 1_001, timescale: 30_000)
        }
        func xmlTime(_ frame: Int64) -> String { "\(frame * 1_001)/30000s" }
        let timecodeStart: Int64 = 3_596 // 00:01:59;28
        let sequenceStart: Int64 = 17_982 // 00:10:00;00
        guard source.frameIndex.samples.count == 70, !source.frameIndex.isVariableFrameRate,
              source.frameIndex.samples.first?.duration == (try pictureTime(1)),
              source.audio?.sampleRate == 48_000, source.audio?.channels == 1 else {
            throw ContractError.invalid("Use the 70-frame 29.97 drop-frame fixture with 48 kHz mono PCM.")
        }
        let media = source.url.absoluteString.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let original = Data("""
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10"><resources>
            <format id="r1" frameDuration="1001/30000s" width="\(source.orientedWidth)" height="\(source.orientedHeight)" colorSpace="1-1-1"/>
            <asset id="r2" start="\(xmlTime(timecodeStart))" duration="\(xmlTime(70))" hasVideo="1" format="r1" hasAudio="1" audioChannels="1" audioRate="48000">
                <media-rep kind="original-media" src="\(media)"/>
            </asset>
        </resources><project id="fixture-project" uid="fixture-uid" name="Drop-frame cuts">
        <sequence format="r1" duration="\(xmlTime(12))" tcStart="\(xmlTime(sequenceStart))" tcFormat="DF" audioRate="48k">
          <spine offset="\(xmlTime(1))">
            <asset-clip ref="r2" offset="\(xmlTime(sequenceStart - 1))" start="\(xmlTime(timecodeStart + 1))" duration="\(xmlTime(5))" name="Frozen shadows" tcStart="\(xmlTime(timecodeStart))" tcFormat="DF">
                <marker start="\(xmlTime(timecodeStart + 2))" value="After the minute boundary &amp; label skip"/>
                <keyword start="\(xmlTime(timecodeStart + 3))" duration="\(xmlTime(1))" value="Repeat"/>
            </asset-clip>
            <gap offset="\(xmlTime(sequenceStart + 4))" duration="\(xmlTime(2))"/>
            <asset-clip ref="r2" offset="\(xmlTime(sequenceStart + 6))" start="\(xmlTime(timecodeStart + 36))" duration="\(xmlTime(5))" name="Frozen highlights" tcStart="\(xmlTime(timecodeStart))" tcFormat="DF"/>
          </spine>
        </sequence></project></fcpxml>
        """.utf8)
        let input = folder.appendingPathComponent("Verification input.fcpxml")
        try original.write(to: input, options: .withoutOverwriting)
        let roots = [source.url.deletingLastPathComponent()]
        let document = try FCPXMLPreflight.read(original, authorizedMediaRoots: roots, validatingWith: dtd)
        let timeline = try await FCPXMLTimelineMapper.map(document)
        let pictures = timeline.spine.compactMap(\.picture)
        guard pictures.count == 2, pictures[0].sourceFrames == 1..<6, pictures[1].sourceFrames == 36..<41,
              timeline.pictureSources["r2"]?.sourceTimecode?.dropFrame == true else {
            throw ContractError.invalid("The native drop-frame source did not map to the two requested trims.")
        }
        let state = try ProjectCoordinator(root: folder.appendingPathComponent("Library"))
        let theme = try state.createTheme(name: "Drop-frame fixture")
        let project = try state.createProject(name: "Drop-frame cuts", themeID: theme.id)
        _ = try state.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision, timeline: timeline)
        func grade(_ picture: FCPXMLPictureClip, exposure: Double) throws {
            let clip = try state.clip(id: picture.clipInstanceID)
            var recipe = try state.recipe(gradeID: clip.workingGradeID)
            recipe.globalOps.exposureEV = exposure
            _ = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: recipe)
        }
        try grade(pictures[0], exposure: -1)
        try grade(pictures[1], exposure: 1)
        let restored = try await state.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd)
        let current = try state.project(id: project.id)
        let frozen = try FrozenEditorExport(timeline: restored, project: current, state: state,
                                            requestedHandles: RationalTime(ticks: 1, timescale: 1)) { _ in nil }
        let target = folder.appendingPathComponent("Returned timeline.fcpxmld", isDirectory: true)
        let stage = try FCPXMLReturnBundleStage(destination: target)
        defer { try? stage.discard() }
        let job = try state.beginFCPXMLReturnExport(projectID: current.id, expectedRevision: current.revision,
                                                   plan: frozen.plan, stage: stage, dependencies: frozen.dependencyDigests)
        try grade(pictures[0], exposure: 1)
        let changed = try state.clip(id: pictures[0].clipInstanceID).workingGradeID
        let output = try await frozen.render(in: stage, renderer: ColorRenderer(), validatingWith: dtd)
        try state.completeFCPXMLReturnExport(job, bundle: output)
        let cuts = try CanonicalJSON.decode(FCPXMLReturnManifest.self, from: output.manifest).occurrences
        guard cuts.count == 2, cuts[0].binding.gradeID != changed, cuts.map(\.binding) == frozen.plan.bindings,
              cuts[0].binding.handles.exportRange == (try RationalRange(start: pictureTime(0), end: pictureTime(35))),
              cuts[1].binding.handles.exportRange == (try RationalRange(start: pictureTime(7), end: pictureTime(70))),
              cuts.map(\.frameCount) == [35, 63], cuts.compactMap({ $0.linkedAudio?.samples }) == [56_056, 100_901],
              try state.jobState(job) == .succeeded, try VideoMedia.sourceIdentity(source.url).digest == source.sha256 else {
            throw ContractError.invalid("The returned drop-frame cuts changed the frozen grades, handles or PCM coverage.")
        }
        let dark = try await firstFrameMean(target.appendingPathComponent(cuts[0].replacementMediaURL.relativePath))
        let bright = try await firstFrameMean(target.appendingPathComponent(cuts[1].replacementMediaURL.relativePath))
        guard bright > dark + 0.1 else {
            throw ContractError.invalid("The later working-grade edit changed the frozen replacement.")
        }
        try state.verifyIntegrity()
        print("Final Cut drop-frame return passed: two frozen grades, exact one-second handles and whole-frame ranges, and distinct graded pictures.")
        print("Decoded encoded-RGB means: frozen shadows \(dark), frozen highlights \(bright).")
        print(target.path)
    }

    private static func applyFixtureMask(in state: ProjectCoordinator, clipID: UUID, source: VideoSource) throws -> String {
        let clip = try state.clip(id: clipID)
        let asset = try state.asset(id: clip.sourceAssetID)
        guard let index = asset.frameIndexDigest else { throw ContractError.invalid("The picture index is missing.") }
        let sample = source.frameIndex.samples[1]
        let frame = ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: asset.sha256, frameIndexDigest: index, orientation: source.orientation,
            orientedWidth: source.orientedWidth, orientedHeight: source.orientedHeight, sampleIndex: sample.sampleIndex, pts: sample.pts)
        let rectangle = try ManualMaskEdit(operation: .add, shape: .box(
            from: MaskPoint(x: 0.125, y: 0.125), to: MaskPoint(x: 0.5, y: 0.5)))
        _ = try state.saveManualMask(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
            frame: frame, label: "Final Cut verification mask", edits: [rectangle],
            viewport: MaskViewRect(x: 0, y: 0, width: 320, height: 240), previewSourceURL: source.url)
        guard let proposed = try state.manualMasks(projectID: clip.projectID, frame: frame).first else {
            throw ContractError.invalid("The local mask proposal was not saved.")
        }
        _ = try state.reviewMaskRevision(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
            frame: frame, regionID: proposed.id, priorManifestDigest: proposed.manifestDigest,
            sourceRange: proposed.sourceRange, previewSourceURL: source.url)
        guard let approved = try state.manualMasks(projectID: clip.projectID, frame: frame).first,
              approved.reviewState == .approved else { throw ContractError.invalid("The local mask review was not saved.") }
        let manifest = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))
        var recipe = try state.recipe(gradeID: clip.workingGradeID)
        var local = OpsV1.identity
        local.exposureEV = 1
        recipe.localLayers = [LocalLayerV1(id: UUIDv7.make(), maskTrackID: manifest.maskTrackID,
            maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange, opacity: 1, ops: local)]
        _ = try state.commitManualGrade(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
            clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: recipe, label: "Verify masked editor export")
        return approved.manifestDigest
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
#endif
