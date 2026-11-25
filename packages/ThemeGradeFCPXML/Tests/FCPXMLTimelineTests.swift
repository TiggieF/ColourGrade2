import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeFCPXML
@testable import ThemeGradeMedia

@Suite struct FCPXMLTimelineTests {
    @Test func mapsRepeatedClipsWithSeparateOriginsAndPreservesGapAndAudio() async throws {
        let (xml, document, pictureURL) = try fixture()
        let calls = ProbeCalls()
        let timeline = try await FCPXMLTimelineMapper.map(document) { url in
            #expect(url == pictureURL)
            await calls.record()
            return Self.pictureEvidence()
        }

        #expect(await calls.count == 1)
        #expect(timeline.document.originalXML == xml)
        #expect(timeline.originalXMLSHA256 == ContentDigest.sha256(xml))
        #expect(timeline.duration == time(5, 24))
        #expect(timeline.spine.count == 3)
        let first = timeline.spine[0]
        let gap = timeline.spine[1]
        let repeated = timeline.spine[2]
        let firstPicture = try #require(first.picture)
        let repeatedPicture = try #require(repeated.picture)
        #expect(first.item.offset == time(7200))
        #expect(first.timelineRange == range(time(0), time(1, 12)))
        #expect(firstPicture.assetID == "picture")
        #expect(firstPicture.sourceRange == range(time(122, 24), time(124, 24)))
        #expect(firstPicture.sourceFrames == 1..<3)
        #expect(first.item.metadata.first?.value == "Keep")
        #expect(gap.item.kind == .gap)
        #expect(gap.picture == nil)
        #expect(gap.timelineRange == range(time(2, 24), time(3, 24)))
        #expect(repeated.timelineRange == range(time(3, 24), time(5, 24)))
        #expect(repeatedPicture.assetID == firstPicture.assetID)
        #expect(repeatedPicture.clipInstanceID != firstPicture.clipInstanceID)
        #expect(UUIDv7.isValid(firstPicture.clipInstanceID) && UUIDv7.isValid(repeatedPicture.clipInstanceID))
        #expect(repeatedPicture.sourceRange == range(time(125, 24), time(127, 24)))
        #expect(repeatedPicture.sourceFrames == 4..<6)
        #expect(!repeated.item.enabled)
        #expect(timeline.hasConnectedAudio)
        let audio = try #require(first.connectedAudio.first)
        #expect(audio.item.lane == -1)
        #expect(audio.item.offset == time(172803, 48))
        #expect(audio.timelineRange == range(time(1, 48), time(5, 48)))
        #expect(audio.xmlSourceRange == range(time(1, 48000), time(4001, 48000)))
        #expect(audio.asset.originalMedia == .requiresRelink(original: "file:///Offline/Music.wav"))
    }

    @Test(arguments: [
        ("86401/24s", "172801/48s", "between frame boundaries"),
        ("86401/24s", "86399/24s", "outside the asset's declared XML range"),
        ("86401/12s", "172805/24s", "missing an explicit gap"),
        ("86401/12s", "172801/24s", "overlap or are out of order"),
        ("duration=\"5/24s\" tcStart", "duration=\"1/4s\" tcStart", "declared sequence duration"),
        ("86401/12s", "9223372036854775807s", "representable rational time range")
    ])
    func rejectsInvalidXMLTiming(_ original: String, _ replacement: String, _ expected: String) async throws {
        let (_, document, _) = try fixture { $0.replacingOccurrences(of: original, with: replacement) }
        do {
            _ = try await FCPXMLTimelineMapper.map(document) { _ in Self.pictureEvidence() }
            Issue.record("Expected the mapping to reject invalid timing.")
        } catch let error as FCPXMLDiagnostic {
            #expect(error.elementPath?.contains("/spine[1]/") == true)
            #expect(error.detail.contains(expected))
        }
    }

    private enum NativeMismatch: CaseIterable, Sendable {
        case variable, rate, dimensions, decodedPTS, pictureGap, timecode, missingTimecode, nativeCoverage, linkedAudio

        var detail: String {
            switch self {
            case .variable: "variable frame durations"
            case .rate: "frame rate does not match"
            case .dimensions: "dimensions"
            case .decodedPTS: "decoded picture PTS"
            case .pictureGap: "missing, overlapping or misordered"
            case .timecode: "does not confirm the XML asset origin"
            case .missingTimecode: "requires verified native source timecode"
            case .nativeCoverage: "outside native picture coverage"
            case .linkedAudio: "native linked audio"
            }
        }
    }

    @Test(arguments: NativeMismatch.allCases)
    private func rejectsNativeEvidenceMismatch(_ mismatch: NativeMismatch) async throws {
        let (_, document, _) = try fixture {
            if mismatch == .linkedAudio {
                $0.replacingOccurrences(of: "hasVideo=\"1\" format", with: "hasVideo=\"1\" hasAudio=\"1\" audioChannels=\"2\" audioRate=\"48000\" format")
            } else {
                $0
            }
        }
        do {
            _ = try await FCPXMLTimelineMapper.map(document) { _ in Self.pictureEvidence(mismatch) }
            Issue.record("Expected the mapping to reject incompatible media.")
        } catch let error as FCPXMLDiagnostic {
            #expect(error.elementPath?.contains("/spine[1]/asset-clip[") == true)
            #expect(error.detail.contains(mismatch.detail))
        }
    }

    @Test func unresolvedPictureNeverReachesTheProbe() async throws {
        let (_, document, _) = try fixture { xml in
            let resource = xml.range(of: #"src="file://[^"]*/Picture.mov""#, options: .regularExpression)!
            return xml.replacingCharacters(in: resource, with: #"src="file:///Offline/Picture.mov""#)
        }
        do {
            _ = try await FCPXMLTimelineMapper.map(document) { _ in
                Issue.record("An unresolved picture must not reach the native probe.")
                return Self.pictureEvidence()
            }
            Issue.record("Expected a relink diagnostic.")
        } catch let error as FCPXMLDiagnostic {
            #expect(error.kind == .mediaLocation)
            #expect(error.detail.contains("relinked"))
        }
    }

    private func fixture(transform: (String) -> String = { $0 }) throws -> (Data, FCPXMLDocument, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appendingPathComponent("Picture.mov")
        try Data([0]).write(to: picture)
        let xml = Data(transform(Self.xml(picture: picture)).utf8)
        let document = try FCPXMLPreflight.read(xml, authorizedMediaRoots: [folder])
        return (xml, document, picture.resolvingSymlinksInPath())
    }

    private static func xml(picture: URL) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10">
          <resources>
            <format id="video" frameDuration="1/24s" width="1920" height="1080" colorSpace="1-1-1"/>
            <asset id="picture" start="3600s" duration="1/4s" hasVideo="1" format="video">
              <media-rep src="\(picture.absoluteString)"/>
            </asset>
            <asset id="sound" duration="1s" hasAudio="1" audioChannels="2" audioRate="48000">
              <media-rep src="file:///Offline/Music.wav"/>
            </asset>
          </resources>
          <project name="Cut &amp; Gap">
            <sequence format="video" duration="5/24s" tcStart="7200s" tcFormat="NDF">
              <spine>
                <asset-clip ref="picture" offset="7200s" start="86401/24s" duration="1/12s" name="First" tcFormat="NDF">
                  <asset-clip ref="sound" lane="-1" offset="172803/48s" start="1/48000s" duration="1/12s" audioRole="music"/>
                  <marker start="86401/24s" value="Keep"/>
                </asset-clip>
                <gap offset="86401/12s" start="3600s" duration="1/24s"/>
                <asset-clip ref="picture" offset="57601/8s" start="21601/6s" duration="1/12s" name="Repeat" enabled="0"/>
              </spine>
            </sequence>
          </project>
        </fcpxml>
        """
    }

    private static func pictureEvidence(_ mismatch: NativeMismatch? = nil) -> FCPXMLPictureEvidence {
        let count = mismatch == .nativeCoverage ? 5 : 6
        let scale: Int32 = mismatch == .rate ? 25 : 24
        let samples = (0..<count).map { index in
            let ticks = 121 + index + (mismatch == .pictureGap && index > 1 ? 1 : 0)
            let duration = mismatch == .variable && index == 2 ? time(1, 48) : time(1, scale)
            return VideoFrameSample(sampleIndex: index, pts: time(Int64(ticks), scale), duration: duration,
                                    decodeSampleReference: index, isSyncSample: index == 0)
        }
        let timecode = FCPXMLSourceTimecode(first: time(3600), last: time(mismatch == .timecode ? 86407 : Int64(86400 + count - 1), 24),
                                            dropFrame: false)
        return FCPXMLPictureEvidence(sourceSHA256: String(repeating: "1", count: 64),
                                     width: mismatch == .dimensions ? 1280 : 1920, height: 1080,
                                     frameIndex: VideoFrameIndex(samples: samples), decodedFirstPTS: samples[0].pts,
                                     decodedLastPTS: mismatch == .decodedPTS ? time(0) : samples[samples.count - 1].pts,
                                     sourceTimecode: mismatch == .missingTimecode ? nil : timecode, audio: nil)
    }
}

private actor ProbeCalls {
    private(set) var count = 0
    func record() { count += 1 }
}

private func time(_ ticks: Int64, _ timescale: Int32 = 1) -> RationalTime {
    try! RationalTime(ticks: ticks, timescale: timescale)
}

private func range(_ start: RationalTime, _ end: RationalTime) -> RationalRange {
    try! RationalRange(start: start, end: end)
}

@Suite struct FCPXMLNativePictureTests {
    private static let ffmpeg = [ProcessInfo.processInfo.environment["THEMEGRADE_FFMPEG"],
                                 "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        .compactMap { $0 }.first(where: FileManager.default.isExecutableFile(atPath:))

    @Test(.enabled(if: ffmpeg != nil, "FFmpeg is required to generate the independent native timing fixtures."),
          arguments: [false, true])
    func verifiesActualDecodedBoundariesAndTimecodeTrack(_ timecode: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appendingPathComponent("Source.mov")
        let executable = try #require(Self.ffmpeg)
        let ffmpeg = Process()
        ffmpeg.executableURL = URL(fileURLWithPath: executable)
        ffmpeg.arguments = ["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=blue:s=32x32:r=24",
                            "-frames:v", "6", "-threads", "1", "-c:v", "libx264",
                            "-vf", "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
                            "-x264-params", "colorprim=bt709:transfer=bt709:colormatrix=bt709", "-pix_fmt", "yuv420p",
                            "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-color_range", "tv",
                            "-movflags", "+write_colr"]
            + (timecode ? ["-timecode", "01:00:00:00"] : []) + [movie.path]
        try ffmpeg.run()
        ffmpeg.waitUntilExit()
        try #require(ffmpeg.terminationStatus == 0)
        let originalMediaBytes = try Data(contentsOf: movie)

        let assetStart = timecode ? "3600s" : "0s"
        let clipStart = timecode ? "43201/12s" : "1/12s"
        let xml = Data("""
        <fcpxml version="1.10"><resources>
          <format id="format" frameDuration="1/24s" width="32" height="32" colorSpace="1-1-1"/>
          <asset id="asset" start="\(assetStart)" duration="1/4s" hasVideo="1" format="format">
            <media-rep src="\(movie.absoluteString)"/>
          </asset>
        </resources><project><sequence format="format" duration="1/6s"><spine>
          <asset-clip ref="asset" start="\(clipStart)" duration="1/6s"/>
        </spine></sequence></project></fcpxml>
        """.utf8)
        let document = try FCPXMLPreflight.read(xml, authorizedMediaRoots: [folder])
        let timeline = try await FCPXMLTimelineMapper.map(document)
        let evidence = try #require(timeline.pictureSources["asset"])
        #expect(evidence.decodedFirstPTS == time(0))
        #expect(evidence.decodedLastPTS == time(5, 24))
        #expect(evidence.sourceTimecode?.first == (timecode ? time(3600) : nil))
        #expect(evidence.sourceTimecode?.last == (timecode ? time(86405, 24) : nil))
        #expect(timeline.spine[0].picture?.sourceFrames == 2..<6)
        #expect(timeline.spine[0].picture?.sourceRange == range(time(1, 12), time(1, 4)))
        #expect(try Data(contentsOf: movie) == originalMediaBytes)
        #expect(timeline.document.originalXML == xml)
    }
}
