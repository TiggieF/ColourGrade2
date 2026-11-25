import Foundation
import ThemeGradeContracts

public enum FCPXMLPreflight {
    public static let profile = "fcpxml_1_10_cuts_v1"
    public static let supportedVersions = ["1.10"]

    /// Checks the portable cuts profile and keeps the original XML for provenance.
    /// Roots may be supplied by a caller holding native file-access authorization.
    /// Provide the reviewed Apple DTD to validate the XML before applying the cuts profile.
    public static func read(_ xml: Data, authorizedMediaRoots: [URL] = [],
                            validatingWith dtd: FCPXMLDTD? = nil) throws -> FCPXMLDocument {
        try read(xml, local: FCPXMLLocalInput(authorizedRoots: authorizedMediaRoots), dtd: dtd)
    }

    /// Reads a selected .fcpxml document or the fixed Info.fcpxml in a selected .fcpxmld bundle.
    public static func read(contentsOf url: URL, authorizedMediaRoots: [URL] = [],
                            validatingWith dtd: FCPXMLDTD? = nil) throws -> FCPXMLDocument {
        let (data, bundle) = try FCPXMLLocalInput.document(at: url)
        return try read(data, local: FCPXMLLocalInput(authorizedRoots: authorizedMediaRoots, bundle: bundle), dtd: dtd)
    }

    private static func read(_ xml: Data, local: FCPXMLLocalInput, dtd: FCPXMLDTD?) throws -> FCPXMLDocument {
        let (root, elementCount) = try BoundedXML.parse(xml)
        let applicableDTD = root.name == "fcpxml" && root.attributes["version"] == FCPXMLDTD.version ? dtd : nil
        try applicableDTD?.validateScreened(xml)
        return try CutsGrammar(local: local).document(root, xml: xml, count: elementCount,
                                                      validatedDTDSHA256: applicableDTD?.sha256)
    }
}

private struct CutsGrammar {
    let local: FCPXMLLocalInput
    private let zero = try! RationalTime(ticks: 0, timescale: 1)

    func document(_ root: XMLElement, xml: Data, count: Int, validatedDTDSHA256: String?) throws -> FCPXMLDocument {
        guard root.name == "fcpxml" else { throw invalid("Expected the fcpxml root element.", root) }
        let version = try required("version", root)
        guard FCPXMLPreflight.supportedVersions.contains(version) else {
            throw diagnostic(.unsupportedVersion, "Detected FCPXML version “\(displayXMLLabel(version))”.",
                             at: root, action: "Re-export as FCPXML 1.10 or use a rendered-media handoff.")
        }
        try fields(["version"], of: root)
        guard let resources = root.children.first else {
            throw invalid("Expected resources before the selected project.", root)
        }
        if resources.name == "import-options" { throw unsupported(resources) }
        guard resources.name == "resources" else {
            throw invalid("Expected resources before the selected project.", root)
        }
        let (library, event, project) = try selectedProject(in: root)
        let sequence = try onlyChild("sequence", of: project)
        try fields([], of: resources)

        var ids: Set<String> = []
        if let id = project.attributes["id"] { try insertID(id, from: project, into: &ids) }
        var formats: [String: FCPXMLFormat] = [:]
        for element in resources.children {
            let id = try required("id", element)
            try insertID(id, from: element, into: &ids)
            if element.name == "format" { formats[id] = try format(id, from: element) }
        }
        var assets: [String: FCPXMLAsset] = [:]
        for element in resources.children where element.name == "asset" {
            let id = try required("id", element)
            assets[id] = try asset(id, from: element, formats: formats)
        }

        let timeline = try self.sequence(sequence, formats: formats, assets: assets)
        if let extra = resources.children.first(where: { $0.name != "asset" && $0.name != "format" }) {
            throw unsupported(extra)
        }
        return FCPXMLDocument(version: version, originalXML: xml, validatedDTDSHA256: validatedDTDSHA256, elementCount: count,
                              libraryAttributes: library?.attributes, eventAttributes: event?.attributes,
                              projectAttributes: project.attributes, formats: formats, assets: assets,
                              sequence: timeline)
    }

    private func selectedProject(in root: XMLElement)
        throws -> (library: XMLElement?, event: XMLElement?, project: XMLElement) {
        let entries = root.children.dropFirst()
        guard let entry = entries.first else { throw invalid("Expected one selected project.", root) }
        if entries.count > 1 {
            throw diagnostic(.unsupportedFeature, "Only one selected project and its containers are supported.",
                             at: entries[entries.index(after: entries.startIndex)],
                             action: "Re-export the selected project by itself.")
        }
        let library = entry.name == "library" ? entry : nil
        if let library {
            try fields(["location", "colorProcessing"], of: library)
            if let processing = library.attributes["colorProcessing"], processing != "standard" {
                throw unsupported(library, field: "colorProcessing")
            }
        }
        let event = try library.map { try onlyChild("event", of: $0) } ?? (entry.name == "event" ? entry : nil)
        if let event { try fields(["name", "uid"], of: event) }
        let project = try event.map { try onlyChild("project", of: $0) } ?? entry
        guard project.name == "project" else { throw unsupported(project) }
        try fields(["name", "uid", "id", "modDate"], of: project)
        return (library, event, project)
    }

    private func format(_ id: String, from element: XMLElement) throws -> FCPXMLFormat {
        try fields(["id", "name", "frameDuration", "width", "height", "fieldOrder", "paspH", "paspV",
                    "colorSpace", "projection", "stereoscopic"], of: element)
        try empty(element)
        guard let width = Int(try required("width", element)), width > 0,
              let height = Int(try required("height", element)), height > 0 else {
            throw invalid("Format dimensions must be positive integers.", element)
        }
        let colorSpace = try required("colorSpace", element)
        guard colorSpace == "1-1-1 (Rec. 709)" || colorSpace == "1-1-1" else {
            throw unsupported(element, field: "colorSpace")
        }
        if let order = element.attributes["fieldOrder"], order != "progressive" {
            throw unsupported(element, field: "fieldOrder")
        }
        let pixelAspectH = Int(element.attributes["paspH"] ?? "1")
        let pixelAspectV = Int(element.attributes["paspV"] ?? "1")
        guard let pixelAspectH, pixelAspectH > 0, pixelAspectH == pixelAspectV else {
            throw unsupported(element, field: "paspH/paspV")
        }
        for (attribute, baseline) in [("projection", "none"), ("stereoscopic", "mono")] {
            if let value = element.attributes[attribute], value != baseline {
                throw unsupported(element, field: attribute)
            }
        }
        return FCPXMLFormat(id: id, frameDuration: try requiredTime("frameDuration", element, positive: true),
                            width: width, height: height, attributes: element.attributes)
    }

    private func asset(_ id: String, from element: XMLElement,
                       formats: [String: FCPXMLFormat]) throws -> FCPXMLAsset {
        try fields(["id", "name", "uid", "start", "duration", "hasVideo", "hasAudio", "format",
                    "videoSources", "audioSources", "audioChannels", "audioRate"], of: element)
        let hasVideo = try flag("hasVideo", element, default: false)
        let hasAudio = try flag("hasAudio", element, default: false)
        guard hasVideo || hasAudio else { throw invalid("An asset needs declared audio or video.", element) }
        let formatID = element.attributes["format"]
        if hasVideo || formatID != nil {
            _ = try referencedFormat(formatID, attribute: "format", in: element, formats: formats)
        }
        if let sources = element.attributes["videoSources"], sources != (hasVideo ? "1" : "0") {
            throw unsupported(element, field: "videoSources")
        }
        if let sources = element.attributes["audioSources"], sources != (hasAudio ? "1" : "0") {
            throw unsupported(element, field: "audioSources")
        }
        var audioChannels: Int?
        var audioRate: Int?
        if hasAudio {
            audioChannels = Int(try required("audioChannels", element))
            audioRate = Int(try required("audioRate", element))
            guard audioChannels == 1 || audioChannels == 2 else { throw unsupported(element, field: "audioChannels") }
            guard audioRate == 44_100 || audioRate == 48_000 else { throw unsupported(element, field: "audioRate") }
        } else if element.attributes["audioChannels"] != nil || element.attributes["audioRate"] != nil {
            throw invalid("Audio channel and rate attributes require an audio asset.", element)
        }
        let media = try onlyChild("media-rep", of: element)
        try fields(["kind", "src", "sig", "suggestedFilename"], of: media)
        try empty(media)
        if let kind = media.attributes["kind"], kind != "original-media" {
            throw unsupported(media, field: "kind")
        }
        let src = try required("src", media)
        return FCPXMLAsset(id: id, start: try time("start", element) ?? zero,
                           duration: try requiredTime("duration", element, positive: true),
                           formatID: formatID, hasVideo: hasVideo, audioChannels: audioChannels,
                           audioRate: audioRate, originalMedia: try local.media(src, from: media),
                           attributes: element.attributes)
    }

    private func sequence(_ element: XMLElement, formats: [String: FCPXMLFormat],
                          assets: [String: FCPXMLAsset]) throws -> FCPXMLSequence {
        try fields(["format", "duration", "tcStart", "tcFormat", "audioLayout", "audioRate",
                    "renderFormat", "keywords"], of: element)
        let formatID = try required("format", element)
        let format = try referencedFormat(formatID, attribute: "format", in: element, formats: formats)
        let timecode = try timecodeFormat(element)
        if let audio = element.attributes["audioLayout"], audio != "mono" && audio != "stereo" {
            throw unsupported(element, field: "audioLayout")
        }
        let audioRate = element.attributes["audioRate"]
        if let audioRate, audioRate != "44.1k" && audioRate != "48k" {
            throw unsupported(element, field: "audioRate")
        }
        let projectAudioRate = audioRate.map { $0 == "44.1k" ? 44_100 : 48_000 }
        let spine = try onlyChild("spine", of: element)
        try fields(["name", "offset", "lane", "format"], of: spine)
        let spineOffset = try time("offset", spine) ?? zero
        if let lane = spine.attributes["lane"], lane != "0" { throw unsupported(spine, field: "lane") }
        if let id = spine.attributes["format"] {
            let declared = try referencedFormat(id, attribute: "format", in: spine, formats: formats)
            try checkFrameRate(declared, in: spine, expected: format.frameDuration)
        }
        guard !spine.children.isEmpty else { throw invalid("The primary storyline is empty.", spine) }
        let items = try spine.children.map {
            try storyItem($0, connected: false, formats: formats, assets: assets, frameDuration: format.frameDuration)
        }
        var rate = projectAudioRate
        for sound in items where sound.enabled && sound.attributes["srcEnable"] != "video" {
            guard let id = sound.assetID, let assetRate = assets[id]?.audioRate else { continue }
            if let rate, rate != assetRate {
                throw diagnostic(.unsupportedFeature, "Mixed linked audio sample rates at \(sound.elementPath).",
                                 at: element, action: "Use media with a common 44.1 or 48 kHz rate or keep the original audio in the editor.")
            }
            rate = assetRate
        }
        return FCPXMLSequence(formatID: formatID, frameDuration: format.frameDuration,
                              duration: try time("duration", element, positive: true),
                              timecodeStart: try time("tcStart", element), timecodeFormat: timecode,
                              attributes: element.attributes, spineOffset: spineOffset,
                              spineAttributes: spine.attributes, spine: items)
    }

    private func storyItem(_ element: XMLElement, connected: Bool, formats: [String: FCPXMLFormat],
                           assets: [String: FCPXMLAsset], frameDuration: RationalTime) throws -> FCPXMLTimelineItem {
        guard let kind = FCPXMLTimelineItem.Kind(rawValue: element.name),
              !connected || kind == .assetClip else { throw unsupported(element) }
        let baseFields: Set<String> = ["offset", "name", "start", "duration", "enabled"]
        if kind == .gap {
            try fields(baseFields, of: element)
        } else {
            try fields(baseFields.union(["ref", "lane", "srcEnable", "format", "tcStart", "tcFormat",
                                         "modDate", "audioRole", "videoRole"]), of: element)
            _ = try time("tcStart", element)
            _ = try timecodeFormat(element)
        }
        let lane = Int(element.attributes["lane"] ?? "0")
        guard let lane, connected ? lane < 0 : lane == 0 else {
            throw unsupported(element, field: "lane")
        }
        var ref: String?
        var asset: FCPXMLAsset?
        if kind == .assetClip {
            let id = try required("ref", element)
            ref = id
            guard let media = assets[id] else { throw invalid("Unknown asset reference “\(id)”.", element) }
            asset = media
            let enable = element.attributes["srcEnable"] ?? "all"
            guard connected ? (media.hasAudio && !media.hasVideo && ["all", "audio"].contains(enable))
                            : (media.hasVideo && ["all", "video"].contains(enable)) else {
                throw diagnostic(.unsupportedFeature, "Unsupported media components\(element.ownerDescription).",
                                 at: element, action: "Keep picture on the primary storyline and only unchanged audio-only assets on connected lanes.")
            }
            if let localFormat = element.attributes["format"] {
                let declared = try referencedFormat(localFormat, attribute: "format", in: element, formats: formats)
                if !connected { try checkFrameRate(declared, in: element, expected: frameDuration) }
            }
            if !connected, let id = media.formatID, let format = formats[id] {
                try checkFrameRate(format, in: element, expected: frameDuration)
            }
        }
        var audio: [FCPXMLTimelineItem] = []
        var metadata: [FCPXMLMarker] = []
        for child in element.children {
            if FCPXMLMarker.Kind(rawValue: child.name) != nil {
                metadata.append(try marker(child))
            } else if child.name == "asset-clip" && !connected && metadata.isEmpty {
                audio.append(try storyItem(child, connected: true, formats: formats, assets: assets,
                                           frameDuration: frameDuration))
            } else {
                throw unsupported(child)
            }
        }
        guard let duration = try time("duration", element, positive: true) ?? asset?.duration else {
            throw invalid("Missing required @duration.", element)
        }
        return FCPXMLTimelineItem(kind: kind, elementPath: element.path, assetID: ref,
                                 offset: try time("offset", element) ?? zero,
                                 start: try time("start", element) ?? zero, duration: duration,
                                 lane: lane, enabled: try flag("enabled", element, default: true),
                                 attributes: element.attributes, connectedAudio: audio, metadata: metadata)
    }

    private func marker(_ element: XMLElement) throws -> FCPXMLMarker {
        guard let kind = FCPXMLMarker.Kind(rawValue: element.name) else { throw unsupported(element) }
        var attributes: Set<String> = ["start", "duration", "value", "note"]
        if kind == .marker { attributes.insert("completed") }
        try fields(attributes, of: element)
        try empty(element)
        _ = try flag("completed", element, default: false)
        let start = kind == .marker ? try requiredTime("start", element) : try time("start", element)
        guard let value = element.attributes["value"] else { throw invalid("Missing required @value.", element) }
        return FCPXMLMarker(kind: kind, value: value, start: start,
                            duration: try time("duration", element, positive: true), attributes: element.attributes)
    }

    private func fields(_ allowed: Set<String>, of element: XMLElement) throws {
        if let unexpected = element.attributes.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw unsupported(element, field: unexpected)
        }
        if element.hasText { throw invalid("Unexpected text inside <\(element.name)>.", element) }
    }

    private func onlyChild(_ name: String, of element: XMLElement) throws -> XMLElement {
        if let unknown = element.children.first(where: { $0.name != name }) { throw unsupported(unknown) }
        guard let child = element.children.first else { throw invalid("Expected <\(name)>.", element) }
        guard element.children.count == 1 else {
            throw diagnostic(.unsupportedFeature, "Only one <\(name)> is supported here.",
                             at: element.children[1], action: "Re-export a single cuts-only project with one sequence.")
        }
        return child
    }

    private func empty(_ element: XMLElement) throws {
        if let child = element.children.first { throw unsupported(child) }
    }

    private func required(_ key: String, _ element: XMLElement) throws -> String {
        guard let value = element.attributes[key], !value.isEmpty else {
            throw invalid("Missing required @\(key).", element)
        }
        return value
    }

    private func time(_ key: String, _ element: XMLElement, positive: Bool = false) throws -> RationalTime? {
        guard let raw = element.attributes[key] else { return nil }
        let parts = raw.dropLast().split(separator: "/", omittingEmptySubsequences: false)
        guard raw.hasSuffix("s"), (1...2).contains(parts.count),
              let numerator = parts.first, !numerator.isEmpty,
              digits(numerator.first == "-" ? numerator.dropFirst() : numerator),
              let ticks = Int64(numerator), !positive || ticks > 0 else {
            throw invalid("Invalid @\(key) time “\(raw)”.", element)
        }
        var scale: Int32 = 1
        if parts.count == 2 {
            guard digits(parts[1]), let denominator = Int32(parts[1]), denominator > 0 else {
                throw invalid("Invalid @\(key) time “\(raw)”.", element)
            }
            scale = denominator
        }
        return try RationalTime(ticks: ticks, timescale: scale)
    }

    private func requiredTime(_ key: String, _ element: XMLElement, positive: Bool = false) throws -> RationalTime {
        guard let time = try time(key, element, positive: positive) else {
            throw invalid("Missing required @\(key).", element)
        }
        return time
    }

    private func digits(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private func flag(_ key: String, _ element: XMLElement, default fallback: Bool) throws -> Bool {
        guard let value = element.attributes[key] else { return fallback }
        switch value {
        case "0": return false
        case "1": return true
        default: throw invalid("Expected 0 or 1 for @\(key).", element)
        }
    }

    private func timecodeFormat(_ element: XMLElement) throws -> String? {
        if let value = element.attributes["tcFormat"] {
            guard value == "DF" || value == "NDF" else { throw invalid("Invalid timecode format “\(value)”.", element) }
            return value
        }
        return nil
    }

    private func insertID(_ id: String, from element: XMLElement, into ids: inout Set<String>) throws {
        let start = #"[_\p{L}\p{Nl}]"#
        let rest = #"[_\p{L}\p{Nl}\p{Nd}\p{Mc}\p{Mn}\p{Pc}.\-\u00B7]*"#
        guard id.range(of: "\\A" + start + rest + "\\z", options: .regularExpression) != nil else {
            throw invalid("Invalid XML ID “\(id)”.", element)
        }
        guard ids.insert(id).inserted else { throw invalid("Duplicate XML ID “\(id)”.", element) }
    }

    private func referencedFormat(_ id: String?, attribute: String, in element: XMLElement,
                                  formats: [String: FCPXMLFormat]) throws -> FCPXMLFormat {
        guard let id, let format = formats[id] else {
            throw invalid("Unknown @\(attribute) format reference “\(id ?? "missing")”.", element)
        }
        return format
    }

    private func checkFrameRate(_ format: FCPXMLFormat, in element: XMLElement,
                                expected: RationalTime) throws {
        guard format.frameDuration == expected else {
            throw diagnostic(.unsupportedFeature, "Mixed picture frame rates\(element.ownerDescription).",
                             at: element, action: "Use an explicitly approved constant-frame-rate source derivative.")
        }
    }

    private func invalid(_ detail: String, _ element: XMLElement) -> FCPXMLDiagnostic {
        diagnostic(.schema, detail, at: element)
    }

    private func unsupported(_ element: XMLElement, field: String? = nil) -> FCPXMLDiagnostic {
        let name = field.map { "@\($0) on <\(element.name)>" } ?? "<\(element.name)>"
        let action: String
        switch field ?? element.name {
        case "transition":
            action = "Use a cut-only handoff or render the complete transition segment."
        case "timeMap", "conform-rate":
            action = "Pre-render the retimed segment and keep its source mapping."
        case "media", "mc-clip", "ref-clip", "sync-clip", "clip", "spine", "audition":
            action = "Flatten the segment in the editor into supported media."
        case "title", "caption", "lane", "video":
            action = "Finish the visual layer in the editor after grading or provide a flattened source."
        case "customLUTOverride", "colorSpaceOverride", "effect", "filter-video", "filter-video-mask":
            action = "Export a clean duplicate timeline or pre-render the intended appearance."
        case "adjust-transform", "adjust-conform", "adjust-crop", "adjust-stabilization", "adjust-corners":
            action = "Provide a pre-rendered source variant with a new source identity."
        case "colorSpace", "colorProcessing", "fieldOrder", "paspH/paspV":
            action = "Use progressive, square-pixel SDR Rec.709 media."
        case "audioStart", "audioDuration", "audioSources", "audioChannels", "audioRate", "audioLayout",
             "audio-channel-source", "filter-audio", "adjust-volume", "adjust-panner":
            action = "Use an unchanged mono or stereo 44.1 or 48 kHz programme or keep the original audio in the editor."
        default:
            action = "Re-export a supported cuts-only timeline or use a rendered-media handoff."
        }
        return diagnostic(.unsupportedFeature, "Unsupported \(name)\(element.ownerDescription).",
                          at: element, action: action)
    }
}
