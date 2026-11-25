import Foundation
import Testing
import ThemeGradeFCPXML

private func document(story: String = """
    <asset-clip ref="r2" name="L'été &amp; sky" start="3600s" offset="0s" duration="1001/30000s">
      <marker start="3600s" value="Cut &amp; keep"/>
    </asset-clip>
    <gap offset="1001/30000s" duration="2002/30000s"/>
    """, version: String = "1.10") -> String {
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE fcpxml>
    <fcpxml version="\(version)">
      <resources>
        <format id="r1" frameDuration="1001/30000s" width="1920" height="1080" colorSpace="1-1-1 (Rec. 709)"/>
        <asset id="r2" name="Interview" start="3600s" duration="1001/300s" hasVideo="1" format="r1">
          <media-rep kind="original-media" src="file:///Volumes/Media/L%27%C3%A9t%C3%A9.mov"/>
        </asset>
      </resources>
      <project name="Cut &amp; Gap">
        <sequence format="r1" duration="1001/10000s" tcStart="0s" tcFormat="NDF">
          <spine>
            \(story)
          </spine>
        </sequence>
      </project>
    </fcpxml>
    """
}

@Test func acceptsAUTF8CutsAndGapProject() throws {
    let xml = Data(document().utf8)
    let report = try FCPXMLPreflight.read(xml)
    #expect(report.originalXML == xml)
    #expect(report.validatedDTDSHA256 == nil)
    #expect(report.version == "1.10")
    #expect(report.projectName == "Cut & Gap")
    #expect(report.elementCount == 11)
    #expect(report.sequence.spine.count == 2)
    #expect(report.sequence.frameDuration.ticks == 1001)
    #expect(report.sequence.frameDuration.timescale == 30000)
    #expect(report.sequence.spine[0].name == "L'été & sky")
    #expect(report.sequence.spine[0].metadata[0].value == "Cut & keep")
    #expect(report.sequence.spine[1].duration.ticks == 1001)
    #expect(report.sequence.spine[1].duration.timescale == 15000)
    #expect(report.assets["r2"]?.start.ticks == 3600)
}

private let appleDTDPath = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_FCPXML_DTD"]

@Test(.enabled(if: appleDTDPath != nil, "Set THEMEGRADE_TEST_FCPXML_DTD to the reviewed Apple schema."))
func validatesCutsWithReviewedAppleDTD() throws {
    let path = try #require(appleDTDPath)
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    let dtd = try FCPXMLDTD(bytes: bytes)
    let original = Data(document().utf8)
    let validated = try FCPXMLPreflight.read(original, validatingWith: dtd)
    #expect(validated.validatedDTDSHA256 == dtd.sha256)
    #expect(validated.originalXML == original)

    let withoutDoctype = document().replacingOccurrences(of: "<!DOCTYPE fcpxml>\n", with: "")
    #expect(try FCPXMLPreflight.read(Data(withoutDoctype.utf8), validatingWith: dtd).validatedDTDSHA256 == dtd.sha256)

    let rejectedByApple = document().replacingOccurrences(of: "<gap ", with: "<gap colourGradeTest=\"1\" ")
    let invalid = Data(rejectedByApple.utf8)
    do {
        _ = try FCPXMLPreflight.read(invalid, validatingWith: dtd)
        Issue.record("Expected Apple DTD to reject the unknown gap attribute.")
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.kind == .schema)
        #expect(failure.detail.contains("DTD validation failed") && failure.detail.contains("colourGradeTest"))
    }

    let externalDeclaration = document().replacingOccurrences(of: "<!DOCTYPE fcpxml>",
        with: "<!DOCTYPE fcpxml SYSTEM \"https://example.invalid/local-check.dtd\">")
    do {
        _ = try FCPXMLPreflight.read(Data(externalDeclaration.utf8), validatingWith: dtd)
        Issue.record("Expected the declaration screen to reject an external DTD.")
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.kind == .unsafeXML)
    }
}

@Test func rejectsUnreviewedDTDBytes() throws {
    let unreviewed = Data(repeating: 32, count: 40_480)
    do {
        _ = try FCPXMLDTD(bytes: unreviewed)
        Issue.record("Expected the unreviewed DTD to be rejected before parsing.")
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.kind == .unsupportedVersion)
    }
}

@Test func opensBundleInfoAndResolvesItsRelativeMedia() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let bundle = root.appendingPathComponent("Cuts.fcpxmld", isDirectory: true)
    let mediaFolder = bundle.appendingPathComponent("Media", isDirectory: true)
    try FileManager.default.createDirectory(at: mediaFolder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = mediaFolder.appendingPathComponent("L'été.mov")
    try Data().write(to: original)
    let xml = document().replacingOccurrences(of: "file:///Volumes/Media/", with: "Media/")
    try Data(xml.utf8).write(to: bundle.appendingPathComponent("Info.fcpxml"))

    let report = try FCPXMLPreflight.read(contentsOf: bundle)
    #expect(report.assets["r2"]?.originalMedia == .authorizedLocal(
        original: "Media/L%27%C3%A9t%C3%A9.mov", url: original.resolvingSymlinksInPath()))
}

@Test func rejectsUnknownAssetReferencesAsSchemaErrors() throws {
    let xml = document().replacingOccurrences(of: #"ref="r2""#, with: #"ref="missing""#)
    do {
        _ = try FCPXMLPreflight.read(Data(xml.utf8))
        Issue.record("Expected an invalid asset reference.")
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.code == "E_SCHEMA")
        #expect(failure.detail.contains("missing"))
        #expect(failure.elementPath == "/fcpxml/project[2]/sequence[1]/spine[1]/asset-clip[1]")
    }
}

@Test func preservesAudioOnlyConnectionsAndRepeatedPictureUses() throws {
    let xml = document(story: """
        <asset-clip ref="r2" name="First" start="3600s" duration="1001/30000s">
          <asset-clip ref="r3" name="Music" lane="-1" offset="3600s" start="0s" duration="1s" audioRole="music"/>
          <keyword start="3600s" value="Original"/>
        </asset-clip>
        <asset-clip ref="r2" name="Repeat" offset="1001/30000s" start="108001001/30000s"
                    duration="1001/30000s" enabled="0"/>
        """)
        .replacingOccurrences(of: "</resources>", with: """
        <asset id="r3" duration="5s" hasAudio="1" audioChannels="2" audioRate="44100">
          <media-rep src="file:///Volumes/Media/Music.wav"/>
        </asset>
        </resources>
        """)
        .replacingOccurrences(of: "<project", with: #"<library colorProcessing="standard"><event name="Edit"><project"#)
        .replacingOccurrences(of: "</project>", with: "</project></event></library>")
    let report = try FCPXMLPreflight.read(Data(xml.utf8))
    let first = report.sequence.spine[0]
    let second = report.sequence.spine[1]
    #expect(report.eventAttributes?["name"] == "Edit")
    #expect(first.assetID == second.assetID)
    #expect(first.elementPath != second.elementPath)
    #expect(!second.enabled)
    #expect(first.connectedAudio.count == 1)
    let audio = try #require(first.connectedAudio.first)
    #expect(audio.assetID == "r3")
    #expect(audio.offset.ticks == 3600)
    #expect(audio.lane == -1)
    #expect(first.metadata.first?.kind == .keyword)
    #expect(report.assets["r3"]?.audioRate == 44_100)
    #expect(report.assets["r3"]?.originalMedia == .requiresRelink(original: "file:///Volumes/Media/Music.wav"))
}

@Test(arguments: [
    ("transition", "complete transition"),
    ("timeMap", "retimed segment"),
    ("adjust-transform", "pre-rendered source"),
    ("filter-video", "clean duplicate timeline"),
    ("mc-clip", "Flatten"),
    ("sync-clip", "Flatten"),
    ("title", "visual layer")
])
func namesUnsupportedStoryFeatures(_ feature: String, action: String) throws {
    let item = """
    <asset-clip name="Interview Cut" ref="r2" start="3600s" duration="1001/30000s">\(feature == "transition" ? "" : "<\(feature)/>")</asset-clip>
    \(feature == "transition" ? "<transition name=\"Dissolve\"/>" : "")
    """
    let failure = try reject(document(story: item), as: .unsupportedFeature)
    #expect(failure.detail.contains(feature))
    #expect(failure.detail.contains(feature == "transition" ? "Dissolve" : "Interview Cut"))
    #expect(failure.elementPath?.contains("/\(feature)[") == true)
    #expect(failure.action?.contains(action) == true)
}

@Test func explainsVersionMismatchWithoutRewritingInput() throws {
    let failure = try reject(document(version: "1.11"), as: .unsupportedVersion)
    #expect(failure.code == "E_VERSION")
    #expect(failure.detail.contains("1.11"))
    #expect(failure.action?.contains("1.10") == true)
    #expect(FCPXMLPreflight.supportedVersions == ["1.10"])
}

@Test func rejectsDuplicateAndWrongTypeResourceIDs() throws {
    let duplicate = document().replacingOccurrences(of: #"asset id="r2""#, with: #"asset id="r1""#)
    #expect(try reject(duplicate, as: .schema).detail.contains("Duplicate XML ID “r1”"))
    let selfCycle = document().replacingOccurrences(of: #"hasVideo="1" format="r1""#,
                                                    with: #"hasVideo="1" format="r2""#)
    #expect(try reject(selfCycle, as: .schema).detail.contains("Unknown @format format reference “r2”"))
}

@Test func rejectsMixedFrameRatesAndColorOverrides() throws {
    let mixed = document()
        .replacingOccurrences(of: "</resources>", with: """
        <format id="r9" frameDuration="1/30s" width="1920" height="1080" colorSpace="1-1-1"/>
        </resources>
        """)
        .replacingOccurrences(of: #"hasVideo="1" format="r1""#, with: #"hasVideo="1" format="r9""#)
    let wrongRate = try reject(mixed, as: .unsupportedFeature)
    #expect(wrongRate.detail.contains("Mixed picture frame rates"))
    #expect(wrongRate.detail.contains("L'été & sky"))

    let existingLUT = document().replacingOccurrences(of: #"hasVideo="1""#,
                                                      with: #"hasVideo="1" customLUTOverride="Camera look""#)
    let wrongLook = try reject(existingLUT, as: .unsupportedFeature)
    #expect(wrongLook.detail.contains("@customLUTOverride"))
    #expect(wrongLook.action?.contains("clean duplicate timeline") == true)
}

@Test func refusesActiveDeclarationsAndNamespacedMarkup() throws {
    let externalSubset = document().replacingOccurrences(of: "<!DOCTYPE fcpxml>",
                                                         with: #"<!DOCTYPE fcpxml SYSTEM "local-test.dtd">"#)
    #expect(try reject(externalSubset, as: .unsafeXML).detail.contains("subsets are prohibited"))
    let internalSubset = document().replacingOccurrences(of: "<!DOCTYPE fcpxml>", with: "<!DOCTYPE fcpxml []>")
    _ = try reject(internalSubset, as: .unsafeXML)
    let namespace = document().replacingOccurrences(of: "<fcpxml ",
                                                     with: #"<fcpxml xmlns:xi="http://www.w3.org/2001/XInclude" "#)
    _ = try reject(namespace, as: .unsafeXML)

    let falseDeclaration = document().replacingOccurrences(of: "UTF-8", with: "ISO-8859-1")
    _ = try reject(falseDeclaration, as: .unsafeXML)
    let comment = document().replacingOccurrences(of: "<!DOCTYPE fcpxml>",
                                                  with: "<!-- Demonstration string: <!DOCTYPE example> -->\n<!DOCTYPE fcpxml>")
    #expect(try FCPXMLPreflight.read(Data(comment.utf8)).version == "1.10")
    do {
        _ = try FCPXMLPreflight.read(Data([0xff, 0xfe, 0x00, 0x61]))
        Issue.record("Expected to reject XML outside UTF-8.")
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.kind == .unsafeXML)
    }
}

@Test func rejectsMalformedXMLAndInvalidTimeArithmetic() throws {
    let duplicateAttribute = document().replacingOccurrences(of: #"name="Cut &amp; Gap""#,
                                                              with: #"name="First" name="Second""#)
    _ = try reject(duplicateAttribute, as: .schema)
    _ = try reject(document() + "<trailing/>", as: .schema)
    let overflow = document().replacingOccurrences(of: "2002/30000s", with: "9223372036854775808s")
    #expect(try reject(overflow, as: .schema).detail.contains("Invalid @duration"))
    let denominator = document().replacingOccurrences(of: "2002/30000s", with: "1/0s")
    #expect(try reject(denominator, as: .schema).detail.contains("Invalid @duration"))
}

@Test func boundsInputBytesDepthAndElementCount() throws {
    do {
        _ = try FCPXMLPreflight.read(Data(count: 64 * 1024 * 1024 + 1))
        Issue.record("Expected to reject oversized XML.")
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.code == "E_RESOURCE_LIMIT")
        #expect(failure.detail.contains("64 MiB"))
    }
    let nested = String(repeating: "<element>", count: 65) + String(repeating: "</element>", count: 65)
    #expect(try reject(nested, as: .limitExceeded).detail.contains("64 levels"))
    let many = "<fcpxml>" + String(repeating: "<gap/>", count: 100_000) + "</fcpxml>"
    #expect(try reject(many, as: .limitExceeded).detail.contains("100,000 elements"))
}

@Test func refusesNetworkMediaAndRelativePathsOutsideTheBundle() throws {
    let remote = document().replacingOccurrences(of: "file:///Volumes/Media/", with: "https://example.invalid/")
    let failure = try reject(remote, as: .mediaLocation)
    #expect(failure.elementPath?.contains("/media-rep[") == true)
    #expect(failure.action?.contains("authorized local file") == true)
    let traversal = document().replacingOccurrences(of: "file:///Volumes/Media/", with: "Media/%2e%2e/")
    _ = try reject(traversal, as: .mediaLocation)
}

@Test func bundleRelinksMissingMediaAndRejectsAnEscapingSymlink() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let bundle = root.appendingPathComponent("Edit.fcpxmld", isDirectory: true)
    let outside = root.appendingPathComponent("Outside", isDirectory: true)
    try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let xml = document().replacingOccurrences(of: "file:///Volumes/Media/", with: "Media/")
    try Data(xml.utf8).write(to: bundle.appendingPathComponent("Info.fcpxml"))
    let unlinked = try FCPXMLPreflight.read(contentsOf: bundle)
    #expect(unlinked.assets["r2"]?.originalMedia == .requiresRelink(original: "Media/L%27%C3%A9t%C3%A9.mov"))

    try FileManager.default.createSymbolicLink(at: bundle.appendingPathComponent("Media"), withDestinationURL: outside)
    do {
        _ = try FCPXMLPreflight.read(contentsOf: bundle)
        Issue.record("Expected a symlink that escapes the selected bundle to be refused.")
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.kind == .mediaLocation)
        #expect(failure.detail.contains("escapes its authorized location"))
    }
}

private func reject(_ xml: String, as kind: FCPXMLDiagnostic.Kind) throws -> FCPXMLDiagnostic {
    do {
        _ = try FCPXMLPreflight.read(Data(xml.utf8))
    } catch let failure as FCPXMLDiagnostic {
        #expect(failure.kind == kind)
        return failure
    }
    throw UnexpectedlyAccepted()
}

private struct UnexpectedlyAccepted: Error {}
