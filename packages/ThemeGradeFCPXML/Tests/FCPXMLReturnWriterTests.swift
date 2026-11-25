import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeFCPXML

@Suite struct FCPXMLReturnWriterTests {
    private static let dtdPath = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_FCPXML_DTD"]
    private static let ffmpeg = [ProcessInfo.processInfo.environment["THEMEGRADE_FFMPEG"],
                                 "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        .compactMap { $0 }.first(where: FileManager.default.isExecutableFile(atPath:))

    @Test(.enabled(if: dtdPath != nil && ffmpeg != nil, "Requires the reviewed Apple DTD and FFmpeg fixture generator."))
    func returnsIndependentReplacementsWithExactCutsAndUnchangedAudioAnchors() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try await makeFixture(in: folder)
        let source = fixture.timeline.document
        let xml = source.originalXML
        let timeline = fixture.timeline
        let dtd = fixture.dtd
        let plan = fixture.plan
        let firstArtifact = fixture.first
        let lastArtifact = fixture.last
        let result = try await FCPXMLReturnWriter.build(plan, replacements: [lastArtifact, firstArtifact],
                                                       authorizedMediaRoots: [folder], validatingWith: dtd)

        let returned = try FCPXMLPreflight.read(result.xml, authorizedMediaRoots: [folder], validatingWith: dtd)
        let remapped = try await FCPXMLTimelineMapper.map(returned)
        #expect(try Data(contentsOf: fixture.sourceXML) == xml)
        #expect(timeline.document.originalXML == xml)
        let originalPicture = try #require(timeline.pictureSources["picture"])
        let originalMovie = fixture.sourceXML.deletingPathExtension().appendingPathExtension("mov")
        #expect(try ContentDigest.sha256(Data(contentsOf: originalMovie)) == originalPicture.sourceSHA256)
        #expect(returned.projectName == "Cut & Gap — ThemeGrade v3")
        #expect(returned.projectAttributes["uid"] != source.projectAttributes["uid"])
        #expect(returned.projectAttributes["id"] != source.projectAttributes["id"])
        #expect(returned.libraryAttributes == nil)
        #expect(returned.validatedDTDSHA256 == dtd.sha256)
        #expect(remapped.spine.map(\.timelineRange) == timeline.spine.map(\.timelineRange))
        #expect(returned.sequence.spine.map(\.offset) == source.sequence.spine.map(\.offset))
        #expect(returned.sequence.spine.map(\.kind) == [.assetClip, .gap, .assetClip])
        #expect(returned.sequence.spine.map(\.name) == ["Été & Sam's clip", "Keep gap", "Repeat"])
        #expect(returned.sequence.spine.map(\.enabled) == [true, true, false])
        #expect(returned.sequence.spine.map(\.start) == [time(1, 24), time(3600), time(21601, 6)])
        #expect(returned.sequence.spine[0].metadata.map(\.value) == ["A < B & café", "A & B"])
        #expect(returned.sequence.spine[0].metadata.map(\.start) == [time(1, 24), time(1, 12)])
        #expect(returned.sequence.spine[0].metadata.map(\.duration) == [nil, time(1, 24)])
        #expect(returned.sequence.spine[0].connectedAudio[0].offset == time(1, 16))
        #expect(remapped.spine[0].connectedAudio[0].timelineRange == timeline.spine[0].connectedAudio[0].timelineRange)
        #expect(remapped.spine[0].connectedAudio[0].xmlSourceRange == timeline.spine[0].connectedAudio[0].xmlSourceRange)
        #expect(returned.assets["music"]?.originalMedia == source.assets["music"]?.originalMedia)
        #expect(returned.sequence.spine[0].assetID != returned.sequence.spine[2].assetID)
        let firstAsset = try #require(remapped.spine[0].picture.flatMap { returned.assets[$0.assetID] })
        let lastAsset = try #require(remapped.spine[2].picture.flatMap { returned.assets[$0.assetID] })
        #expect(firstAsset.audioChannels == 1 && firstAsset.audioRate == 48000)
        #expect(!lastAsset.hasAudio)
        if case let .authorizedLocal(_, url) = firstAsset.originalMedia {
            #expect(url.lastPathComponent == firstArtifact.mediaURL.lastPathComponent)
        } else {
            Issue.record("The escaped replacement URL did not resolve.")
        }

        #expect(result.manifest.originalXMLSHA256 == ContentDigest.sha256(xml))
        #expect(result.manifest.outputXMLSHA256 == ContentDigest.sha256(result.xml))
        #expect(result.manifest.projectUID == returned.projectAttributes["uid"])
        #expect(result.manifest.connectedAudio.count == 1)
        #expect(result.manifest.connectedAudio.first?.needsRelink == false)
        #expect(result.manifest.occurrences.map(\.binding.gradeID) == [firstArtifact.binding.gradeID, lastArtifact.binding.gradeID])
        #expect(result.manifest.occurrences.map(\.binding.handles.suppliedBefore) == [time(1, 24), time(1, 12)])
        #expect(result.manifest.occurrences.map(\.binding.handles.suppliedAfter) == [time(1, 12), time(0)])
        #expect(result.manifest.occurrences.map(\.preservesSourceTimecode) == [false, true])
        #expect(result.handoffReport.contains("Source timecode was retained in the manifest"))
    }

    @Test(.enabled(if: dtdPath != nil && ffmpeg != nil, "Requires the reviewed Apple DTD and FFmpeg fixture generator."))
    func refusesMismatchedGradeMediaAndAudioReceipts() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try await makeFixture(in: folder)
        let first = fixture.first
        let last = fixture.last
        let wrongDigest = FCPXMLRenderedReplacement(binding: first.binding, mediaURL: first.mediaURL,
            mediaSHA256: digest("different file"), presentationRange: first.presentationRange, audio: first.audio)
        let wrongDuration = FCPXMLRenderedReplacement(binding: first.binding, mediaURL: first.mediaURL,
            mediaSHA256: first.mediaSHA256, presentationRange: try range(time(0), time(1, 6)), audio: first.audio)
        let wrongAudio = FCPXMLRenderedReplacement(binding: first.binding, mediaURL: first.mediaURL,
            mediaSHA256: first.mediaSHA256, presentationRange: first.presentationRange, audio: nil)
        let reusedFile = FCPXMLRenderedReplacement(binding: last.binding, mediaURL: first.mediaURL,
            mediaSHA256: first.mediaSHA256, presentationRange: last.presentationRange, audio: nil)
        let stalePlan = try FCPXMLReturnPlan(timeline: fixture.timeline, exportVersion: 3, grades: [
            first.binding.clipInstanceID: FCPXMLReturnGrade(gradeID: UUIDv7.make(),
                recipeSHA256: first.binding.recipeSHA256, requestedHandles: first.binding.handles.requested),
            last.binding.clipInstanceID: FCPXMLReturnGrade(gradeID: last.binding.gradeID,
                recipeSHA256: last.binding.recipeSHA256, requestedHandles: last.binding.handles.requested)
        ])
        for (plan, evidence, detail) in [
            (fixture.plan, [first], "every frozen occurrence"),
            (fixture.plan, [first, first], "Duplicate replacement"),
            (stalePlan, [first, last], "every frozen occurrence"),
            (fixture.plan, [wrongDigest, last], "SHA-256 differs"),
            (fixture.plan, [wrongDuration, last], "duration does not cover"),
            (fixture.plan, [wrongAudio, last], "matching the original linked audio"),
            (fixture.plan, [first, reusedFile], "own replacement file")
        ] {
            do {
                _ = try await FCPXMLReturnWriter.build(plan, replacements: evidence,
                    authorizedMediaRoots: [folder], validatingWith: fixture.dtd)
                Issue.record("Unexpected return with mismatched replacement evidence.")
            } catch let error as FCPXMLDiagnostic {
                #expect(error.detail.contains(detail))
            }
        }
    }

    @Test(.enabled(if: dtdPath != nil && ffmpeg != nil, "Requires the reviewed Apple DTD and FFmpeg fixture generator."))
    func publishesRelocatableBundleWithoutReplacingAnExistingDestination() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try await makeFixture(in: folder)
        let destination = folder.appendingPathComponent("Graded & checked.fcpxmld", isDirectory: true)
        let stage = try FCPXMLReturnBundleStage(destination: destination)
        let staged = try [fixture.first, fixture.last].map { original in
            let copy = stage.mediaDirectory.appendingPathComponent(original.mediaURL.lastPathComponent)
            try FileManager.default.copyItem(at: original.mediaURL, to: copy)
            return FCPXMLRenderedReplacement(binding: original.binding, mediaURL: copy,
                mediaSHA256: original.mediaSHA256, presentationRange: original.presentationRange, audio: original.audio)
        }
        let result = try await stage.prepare(fixture.plan, replacements: staged, authorizedMediaRoots: [folder],
                                             validatingWith: fixture.dtd)
        #expect(!FileManager.default.fileExists(atPath: destination.path))

        let marker = Data("Existing output".utf8)
        try marker.write(to: destination, options: .withoutOverwriting)
        #expect(throws: FCPXMLDiagnostic.self) { try result.publish() }
        #expect(try Data(contentsOf: destination) == marker)
        try FileManager.default.removeItem(at: destination)
        try result.publish()
        #expect(!FileManager.default.fileExists(atPath: stage.directory.path))
        let published = try FCPXMLPreflight.read(contentsOf: destination, authorizedMediaRoots: [folder], validatingWith: fixture.dtd)
        let mapped = try await FCPXMLTimelineMapper.map(published)
        #expect(mapped.spine.map(\.timelineRange) == fixture.timeline.spine.map(\.timelineRange))
        for picture in mapped.spine.compactMap(\.picture) {
            let asset = try #require(published.assets[picture.assetID])
            if case let .authorizedLocal(original, url) = asset.originalMedia {
                #expect(original.hasPrefix("Media/"))
                #expect(url.deletingLastPathComponent().path == result.destination.appendingPathComponent("Media").path)
            } else {
                Issue.record("A relocated replacement did not resolve inside the published bundle.")
            }
        }
        let manifest = try Data(contentsOf: destination.appendingPathComponent("ThemeGrade-Manifest.json"))
        #expect(manifest == result.manifest)
        #expect(!String(decoding: manifest, as: UTF8.self).contains(stage.directory.lastPathComponent))
    }

    private struct Fixture {
        let sourceXML: URL
        let dtd: FCPXMLDTD
        let timeline: FCPXMLTimeline
        let plan: FCPXMLReturnPlan
        let first: FCPXMLRenderedReplacement
        let last: FCPXMLRenderedReplacement
    }

    private func makeFixture(in folder: URL) async throws -> Fixture {
        let original = folder.appendingPathComponent("Original.mov")
        let firstMovie = folder.appendingPathComponent("Été & Sam's grade.mov")
        let secondMovie = folder.appendingPathComponent("Second grade.mov")
        let connected = folder.appendingPathComponent("Music.wav")
        try movie(original, frames: 6, color: "blue", timecode: "01:00:00:00", audio: true)
        try movie(firstMovie, frames: 5, color: "red", timecode: nil, audio: true)
        try movie(secondMovie, frames: 4, color: "green", timecode: "01:00:00:02", audio: false)
        try generate(["-f", "lavfi", "-i", "sine=sample_rate=48000:duration=1", "-c:a", "pcm_s24le", connected.path])

        let dtd = try FCPXMLDTD(bytes: Data(contentsOf: URL(fileURLWithPath: #require(Self.dtdPath))))
        let xml = Data(Self.xml(original: original, connected: connected).utf8)
        let sourceXML = folder.appendingPathComponent("Original.fcpxml")
        try xml.write(to: sourceXML)
        let source = try FCPXMLPreflight.read(contentsOf: sourceXML, authorizedMediaRoots: [folder], validatingWith: dtd)
        let timeline = try await FCPXMLTimelineMapper.map(source)
        let first = try #require(timeline.spine[0].picture)
        let repeated = try #require(timeline.spine[2].picture)
        let firstGrade = FCPXMLReturnGrade(gradeID: UUIDv7.make(), recipeSHA256: digest("first recipe"), requestedHandles: time(1, 12))
        let secondGrade = FCPXMLReturnGrade(gradeID: UUIDv7.make(), recipeSHA256: digest("second recipe"), requestedHandles: time(1, 12))
        let plan = try FCPXMLReturnPlan(timeline: timeline, exportVersion: 3,
                                       grades: [first.clipInstanceID: firstGrade, repeated.clipInstanceID: secondGrade])
        let firstBinding = try #require(plan.bindings.first)
        let lastBinding = try #require(plan.bindings.last)
        let firstArtifact = try FCPXMLRenderedReplacement(binding: firstBinding, mediaURL: firstMovie,
            mediaSHA256: ContentDigest.sha256(Data(contentsOf: firstMovie)), presentationRange: range(time(0), time(5, 24)),
            audio: FCPXMLReplacementAudio(sampleRate: 48000, channels: 1, samples: 10000,
                                         startRoundingDisplacement: time(0), endRoundingDisplacement: time(0)))
        let lastArtifact = try FCPXMLRenderedReplacement(binding: lastBinding, mediaURL: secondMovie,
            mediaSHA256: ContentDigest.sha256(Data(contentsOf: secondMovie)), presentationRange: range(time(0), time(1, 6)),
            audio: nil)
        return Fixture(sourceXML: sourceXML, dtd: dtd, timeline: timeline, plan: plan,
                       first: firstArtifact, last: lastArtifact)
    }

    private func movie(_ target: URL, frames: Int, color: String, timecode: String?, audio: Bool) throws {
        let audioDuration = frames == 5 ? "0.2083333333" : "0.25"
        var options = ["-f", "lavfi", "-i", "color=c=\(color):s=32x32:r=24"]
        if audio {
            options += ["-f", "lavfi", "-i", "sine=sample_rate=48000:duration=\(audioDuration)", "-c:a", "pcm_s24le"]
        }
        options += ["-frames:v", String(frames), "-threads", "1", "-c:v", "prores_ks", "-profile:v", "3",
                    "-vf", "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
                    "-pix_fmt", "yuv422p10le", "-color_primaries", "bt709", "-color_trc", "bt709",
                    "-colorspace", "bt709", "-movflags", "+write_colr"]
        if let timecode { options += ["-timecode", timecode] }
        try generate(options + [target.path])
    }

    private func generate(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try #require(Self.ffmpeg))
        process.arguments = ["-hide_banner", "-loglevel", "error"] + arguments
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    private static func xml(original: URL, connected: URL) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10">
          <resources>
            <format id="video" frameDuration="1/24s" width="32" height="32" colorSpace="1-1-1"/>
            <asset id="picture" start="3600s" duration="1/4s" hasVideo="1" hasAudio="1" audioChannels="1" audioRate="48000" format="video">
              <media-rep src="\(original.absoluteString)"/>
            </asset>
            <asset id="music" duration="1s" hasAudio="1" audioChannels="1" audioRate="48000">
              <media-rep src="\(connected.absoluteString)"/>
            </asset>
          </resources>
          <library location="file:///Original.fcpbundle" colorProcessing="standard">
            <event name="Edit" uid="input-event">
              <project name="Cut &amp; Gap" uid="input-project" id="oldProject">
                <sequence format="video" duration="5/24s" tcStart="7200s" tcFormat="NDF" audioRate="48k">
                  <spine>
                    <asset-clip ref="picture" offset="7200s" start="86401/24s" duration="1/12s" name="Été &amp; Sam's clip" tcStart="3600s" tcFormat="NDF">
                      <asset-clip ref="music" lane="-1" offset="172803/48s" start="1/48000s" duration="1/12s" audioRole="music"/>
                      <marker start="86401/24s" value="A &lt; B &amp; café"/>
                      <keyword start="43201/12s" duration="1/24s" value="A &amp; B"/>
                    </asset-clip>
                    <gap offset="86401/12s" start="3600s" duration="1/24s" name="Keep gap"/>
                    <asset-clip ref="picture" offset="57601/8s" start="21601/6s" duration="1/12s" name="Repeat" enabled="0" srcEnable="video"/>
                  </spine>
                </sequence>
              </project>
            </event>
          </library>
        </fcpxml>
        """
    }

    private func digest(_ text: String) -> String { ContentDigest.sha256(Data(text.utf8)) }

    private func time(_ ticks: Int64, _ timescale: Int32 = 1) -> RationalTime {
        try! RationalTime(ticks: ticks, timescale: timescale)
    }

    private func range(_ start: RationalTime, _ end: RationalTime) throws -> RationalRange {
        try RationalRange(start: start, end: end)
    }
}
