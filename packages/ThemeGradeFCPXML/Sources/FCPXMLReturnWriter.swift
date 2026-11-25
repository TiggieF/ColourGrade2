import Foundation
import ThemeGradeContracts
import ThemeGradeMedia

public struct FCPXMLReturnOccurrence: Codable, Sendable {
    public let binding: FCPXMLReplacementBinding
    public let clipName: String?
    public let enabled: Bool
    public let timelineRange: RationalRange
    public let originalMediaURL: URL
    public let originalXMLSourceRange: RationalRange
    public let originalTimecode: FCPXMLSourceTimecode?
    public let replacementAssetID: String
    public let replacementMediaURL: URL
    public let replacementSHA256: String
    public let codec: String
    public let colorProfile: ColorProfile
    public let width: Int
    public let height: Int
    public let frameDuration: RationalTime
    public let frameCount: Int
    public let presentationRange: RationalRange
    public let replacementXMLSourceRange: RationalRange
    public let replacementTimecode: FCPXMLSourceTimecode?
    public let preservesSourceTimecode: Bool
    public let linkedAudio: FCPXMLReplacementAudio?
}

public struct FCPXMLReturnConnectedAudio: Codable, Sendable {
    public let elementPath: String
    public let assetID: String
    public let sourceRange: RationalRange
    public let timelineRange: RationalRange
    public let originalReference: String
    public let needsRelink: Bool
}

public struct FCPXMLReturnManifest: Codable, Sendable {
    public let profile: String
    public let dtdSHA256: String
    public let originalXMLSHA256: String
    public let outputXMLSHA256: String
    public let originalProjectName: String?
    public let originalProjectUID: String?
    public let projectName: String
    public let projectUID: String
    public let exportVersion: Int
    public let occurrences: [FCPXMLReturnOccurrence]
    public let connectedAudio: [FCPXMLReturnConnectedAudio]
}

public struct FCPXMLReturn: Sendable {
    public let xml: Data
    public let manifest: FCPXMLReturnManifest
    public let handoffReport: String
}

public enum FCPXMLReturnWriter {
    /// Builds an independent document and handoff report. Replacements inside a
    /// supplied bundle use relative media paths that survive publication by rename.
    public static func build(_ plan: FCPXMLReturnPlan, replacements: [FCPXMLRenderedReplacement],
                             authorizedMediaRoots: [URL], bundleDirectory: URL? = nil,
                             validatingWith dtd: FCPXMLDTD) async throws -> FCPXMLReturn {
        let timeline = plan.timeline
        let original = timeline.document
        guard original.validatedDTDSHA256 == dtd.sha256 else {
            throw diagnostic(.schema, "The original timeline requires the reviewed FCPXML 1.10 DTD before return.")
        }

        var byOccurrence: [UUID: FCPXMLRenderedReplacement] = [:]
        for replacement in replacements {
            let key = replacement.binding.clipInstanceID
            guard byOccurrence.updateValue(replacement, forKey: key) == nil else {
                throw diagnostic(.input, "Duplicate replacement for occurrence \(key.uuidString).")
            }
        }
        guard replacements.count == plan.bindings.count,
              plan.bindings.allSatisfy({ byOccurrence[$0.clipInstanceID]?.binding == $0 }) else {
            throw diagnostic(.mediaMismatch, "Replacement evidence must match every frozen occurrence, source, grade and handle range.")
        }

        let bundle = try bundleDirectory.map(FCPXMLLocalInput.MediaRoot.init)
        let local = try FCPXMLLocalInput(authorizedRoots: authorizedMediaRoots, bundle: bundle)
        let originalURLs = Set(original.assets.values.compactMap(authorizedURL))
        var outputURLs: Set<URL> = []
        var reservedIDs = Set(original.assets.keys).union(original.formats.keys)
        if let previousID = original.projectAttributes["id"] { reservedIDs.insert(previousID) }
        let projectUID = UUIDv7.make().uuidString
        let projectID = availableID("tg-project-\(projectUID)", reserving: &reservedIDs)
        let projectName = "\(original.projectName ?? "Untitled") — ThemeGrade v\(plan.exportVersion)"

        let resources = element("resources")
        for format in original.formats.values.sorted(by: { $0.id < $1.id }) {
            resources.addChild(element("format", format.attributes))
        }
        let connected = timeline.spine.flatMap(\.connectedAudio)
        try addRetainedAudio(connected, to: resources, from: original, local: local)

        var picturesByURL: [URL: FCPXMLPictureEvidence] = [:]
        var occurrences: [FCPXMLReturnOccurrence] = []
        let spine = element("spine", original.sequence.spineAttributes)
        for mapped in timeline.spine {
            try Task.checkCancellation()
            guard let picture = mapped.picture else {
                spine.addChild(try storyElement(mapped.item))
                continue
            }
            guard let artifact = byOccurrence[picture.clipInstanceID], ContentDigest.isValid(artifact.mediaSHA256),
                  let asset = original.assets[picture.assetID], let formatID = asset.formatID,
                  let format = original.formats[formatID], let source = timeline.pictureSources[picture.assetID],
                  let originalURL = authorizedURL(asset) else {
                throw returnDiagnostic(.mediaMismatch, "Missing original picture or valid replacement digest.", at: mapped.item)
            }
            let owner = XMLElement(name: "asset-clip", attributes: mapped.item.attributes, line: 0, parent: nil)
            guard artifact.mediaURL.isFileURL, artifact.mediaURL.pathExtension.lowercased() == "mov",
                  case let .authorizedLocal(_, url) = try local.media(artifact.mediaURL.absoluteString, from: owner) else {
                throw returnDiagnostic(.mediaLocation, "Replacement must be a MOV in an authorized local media directory.", at: mapped.item)
            }
            guard !originalURLs.contains(url), outputURLs.insert(url).inserted else {
                throw returnDiagnostic(.mediaMismatch, "Each occurrence needs its own replacement file at a new media location.", at: mapped.item)
            }

            do {
                let verified = try await FCPXMLReplacementMedia.verify(artifact, at: url, originalAsset: asset,
                    originalPicture: source, format: format, clip: mapped.item)
                let assetID = availableID("tg-media-\(picture.clipInstanceID.uuidString)", reserving: &reservedIDs)
                let origin = try verified.sourceTimecode?.first ?? RationalTime(ticks: 0, timescale: 1)
                let duration = try artifact.presentationRange.end.subtracting(artifact.presentationRange.start)
                let clipStart = try origin.adding(artifact.binding.handles.suppliedBefore)
                let clipEnd = try clipStart.adding(mapped.item.duration)
                let retainedTimecode = try preservesTimecode(source: source, replacement: verified, artifact: artifact)
                let assetName = asset.attributes["name"] ?? originalURL.deletingPathExtension().lastPathComponent
                let reference = try replacementReference(for: url, inside: bundle, local: local, owner: owner)
                resources.addChild(replacementAsset(assetID, name: assetName, formatID: formatID, reference: reference,
                                                    start: origin, duration: duration, audio: artifact.audio))
                spine.addChild(try storyElement(mapped.item, replacementID: assetID, clipStart: clipStart,
                                                origin: origin, timecode: verified.sourceTimecode))
                picturesByURL[url] = verified
                occurrences.append(FCPXMLReturnOccurrence(binding: artifact.binding, clipName: mapped.item.name,
                    enabled: mapped.item.enabled, timelineRange: mapped.timelineRange, originalMediaURL: originalURL,
                    originalXMLSourceRange: picture.xmlSourceRange, originalTimecode: source.sourceTimecode,
                    replacementAssetID: assetID, replacementMediaURL: reference, replacementSHA256: verified.sourceSHA256,
                    codec: "prores422hq", colorProfile: .rec709, width: verified.width, height: verified.height,
                    frameDuration: format.frameDuration, frameCount: verified.frameIndex.samples.count,
                    presentationRange: artifact.presentationRange, replacementXMLSourceRange: try RationalRange(start: clipStart, end: clipEnd),
                    replacementTimecode: verified.sourceTimecode, preservesSourceTimecode: retainedTimecode,
                    linkedAudio: artifact.audio))
            } catch is CancellationError {
                throw CancellationError()
            } catch is FCPXMLTimeOverflow {
                throw returnDiagnostic(.limitExceeded, "Replacement timing exceeds the representable rational time range.", at: mapped.item)
            } catch {
                throw returnDiagnostic(.mediaMismatch, error.localizedDescription, at: mapped.item)
            }
        }

        var sequenceAttributes = original.sequence.attributes
        sequenceAttributes["duration"] = xmlTime(timeline.duration)
        let sequence = element("sequence", sequenceAttributes)
        sequence.addChild(spine)
        let project = element("project", ["id": projectID, "uid": projectUID, "name": projectName])
        project.addChild(sequence)
        let root = element("fcpxml", ["version": FCPXMLDTD.version])
        root.addChild(resources)
        root.addChild(project)

        let output = XMLDocument(rootElement: root)
        output.version = "1.0"
        output.characterEncoding = "UTF-8"
        let doctype = XMLDTD()
        doctype.name = "fcpxml"
        output.dtd = doctype
        let xml = output.xmlData(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
        let reparsed = try FCPXMLPreflight.read(xml, local: local, dtd: dtd)
        let verifiedPictures = picturesByURL
        let remapped = try await FCPXMLTimelineMapper.map(reparsed) { url in
            guard let evidence = verifiedPictures[url] else {
                throw VideoMediaError.read("The returned asset does not reference a verified replacement.")
            }
            return evidence
        }
        try verifyTimeline(original: timeline, returned: remapped, occurrences: occurrences)
        let manifest = FCPXMLReturnManifest(profile: FCPXMLPreflight.profile, dtdSHA256: dtd.sha256,
            originalXMLSHA256: timeline.originalXMLSHA256, outputXMLSHA256: ContentDigest.sha256(xml),
            originalProjectName: original.projectName, originalProjectUID: original.projectAttributes["uid"],
            projectName: projectName, projectUID: projectUID, exportVersion: plan.exportVersion,
            occurrences: occurrences, connectedAudio: connected.map { connectedAudioRecord($0, in: reparsed) })
        return FCPXMLReturn(xml: xml, manifest: manifest, handoffReport: report(manifest))
    }

    private static func addRetainedAudio(_ audio: [FCPXMLConnectedAudio], to resources: Foundation.XMLElement,
                                         from document: FCPXMLDocument, local: FCPXMLLocalInput) throws {
        guard !audio.isEmpty else { return }
        let (root, _) = try BoundedXML.parse(document.originalXML)
        let IDs = Set(audio.map(\.asset.id))
        for asset in root.children.first?.children ?? [] where asset.attributes["id"].map(IDs.contains) == true {
            guard let id = asset.attributes["id"], let mappedAsset = document.assets[id],
                  let media = asset.children.first, let reference = media.attributes["src"] else {
                throw diagnostic(.schema, "A retained connected-audio resource is missing its original media reference.")
            }
            var attributes = media.attributes
            if URLComponents(string: reference)?.scheme == nil {
                guard let url = authorizedURL(mappedAsset) else {
                    throw diagnostic(.mediaLocation, "Relink the relative connected-audio reference for asset “\(displayXMLLabel(id))” before returning a standalone document.")
                }
                attributes["src"] = url.absoluteString
            }
            if let previouslyAuthorized = authorizedURL(mappedAsset) {
                guard case let .authorizedLocal(_, resolved) = try local.media(attributes["src"] ?? reference, from: media),
                      resolved == previouslyAuthorized else {
                    throw diagnostic(.mediaLocation, "Reauthorize the original connected-audio location for asset “\(displayXMLLabel(id))”.")
                }
            }
            let copy = element("asset", mappedAsset.attributes)
            copy.addChild(element("media-rep", attributes))
            resources.addChild(copy)
        }
    }

    private static func replacementReference(for url: URL, inside bundle: FCPXMLLocalInput.MediaRoot?,
                                             local: FCPXMLLocalInput, owner: XMLElement) throws -> URL {
        guard let bundle else { return url }
        guard let components = bundle.relativeComponents(for: url.pathComponents),
              components.first == "Media", components.count >= 2 else {
            throw diagnostic(.mediaLocation, "A replacement must be inside the export bundle's Media directory.", at: owner)
        }
        var parts = URLComponents()
        parts.path = components.joined(separator: "/")
        guard let relative = parts.url,
              case let .authorizedLocal(_, resolved) = try local.media(relative.relativeString, from: owner), resolved == url else {
            throw diagnostic(.mediaLocation, "The replacement could not be resolved from its relative bundle path.", at: owner)
        }
        return relative
    }

    private static func replacementAsset(_ id: String, name: String, formatID: String, reference: URL,
                                         start: RationalTime, duration: RationalTime,
                                         audio: FCPXMLReplacementAudio?) -> Foundation.XMLElement {
        var attributes = ["id": id, "name": name, "start": xmlTime(start),
                          "duration": xmlTime(duration), "format": formatID, "hasVideo": "1", "videoSources": "1"]
        if let audio {
            attributes["hasAudio"] = "1"
            attributes["audioSources"] = "1"
            attributes["audioRate"] = String(audio.sampleRate)
            attributes["audioChannels"] = String(audio.channels)
        }
        let asset = element("asset", attributes)
        asset.addChild(element("media-rep", ["kind": "original-media", "src": reference.relativeString]))
        return asset
    }

    private static func storyElement(_ item: FCPXMLTimelineItem, replacementID: String? = nil,
                                     clipStart: RationalTime? = nil, origin: RationalTime? = nil,
                                     timecode: FCPXMLSourceTimecode? = nil,
                                     parentShift: RationalTime? = nil) throws -> Foundation.XMLElement {
        var attributes = item.attributes
        attributes["offset"] = xmlTime(try parentShift.map { try item.offset.adding($0) } ?? item.offset)
        attributes["start"] = xmlTime(clipStart ?? item.start)
        attributes["duration"] = xmlTime(item.duration)
        if let replacementID, let origin {
            attributes["ref"] = replacementID
            if item.attributes["tcStart"] != nil || timecode != nil { attributes["tcStart"] = xmlTime(origin) }
            if item.attributes["tcFormat"] != nil || timecode != nil {
                attributes["tcFormat"] = timecode?.dropFrame == true ? "DF" : "NDF"
            }
        }
        let shift = try clipStart.map { try $0.subtracting(item.start) }
        let node = element(item.kind.rawValue, attributes)
        for audio in item.connectedAudio {
            node.addChild(try storyElement(audio, parentShift: shift))
        }
        for marker in item.metadata {
            var attributes = marker.attributes
            if let start = marker.start {
                attributes["start"] = xmlTime(try shift.map { try start.adding($0) } ?? start)
            }
            if let duration = marker.duration { attributes["duration"] = xmlTime(duration) }
            node.addChild(element(marker.kind.rawValue, attributes))
        }
        return node
    }

    private static func preservesTimecode(source: FCPXMLPictureEvidence, replacement: FCPXMLPictureEvidence,
                                         artifact: FCPXMLRenderedReplacement) throws -> Bool {
        guard let original = source.sourceTimecode, let rendered = replacement.sourceTimecode else { return false }
        let trim = try artifact.binding.handles.exportRange.start.subtracting(source.decodedFirstPTS)
        let intended = try original.first.adding(trim)
        guard rendered.first == intended, rendered.dropFrame == original.dropFrame else {
            throw VideoMediaError.read("Replacement timecode track contradicts the frozen original-source mapping.")
        }
        return true
    }

    private static func verifyTimeline(original: FCPXMLTimeline, returned: FCPXMLTimeline,
                                       occurrences: [FCPXMLReturnOccurrence]) throws {
        let before = original.document.sequence
        let after = returned.document.sequence
        guard original.duration == returned.duration, original.spine.count == returned.spine.count,
              before.attributes.filter({ $0.key != "duration" }) == after.attributes.filter({ $0.key != "duration" }),
              before.spineAttributes == after.spineAttributes else {
            throw diagnostic(.schema, "The returned duplicate changed the sequence.")
        }
        let outputs = Dictionary(uniqueKeysWithValues: occurrences.map { ($0.replacementAssetID, $0) })
        for (old, new) in zip(original.spine, returned.spine) {
            guard old.timelineRange == new.timelineRange, old.item.offset == new.item.offset,
                  try sameItem(old.item, new.item, replacing: old.picture != nil),
                  old.connectedAudio.count == new.connectedAudio.count else {
                throw returnDiagnostic(.schema, "The returned duplicate changed a primary edit.", at: old.item)
            }
            for (a, b) in zip(old.connectedAudio, new.connectedAudio) {
                guard a.timelineRange == b.timelineRange, a.xmlSourceRange == b.xmlSourceRange,
                      a.asset.attributes == b.asset.attributes, try sameItem(a.item, b.item, replacing: false) else {
                    throw returnDiagnostic(.schema, "The returned duplicate changed a connected-audio anchor.", at: a.item)
                }
            }
            if let oldPicture = old.picture, let picture = new.picture, let occurrence = outputs[picture.assetID] {
                let expectedStart = try occurrence.presentationRange.start.adding(occurrence.binding.handles.suppliedBefore)
                let expectedEnd = try expectedStart.adding(old.item.duration)
                guard oldPicture.clipInstanceID == occurrence.binding.clipInstanceID,
                      picture.xmlSourceRange == occurrence.replacementXMLSourceRange,
                      picture.sourceRange.start == expectedStart, picture.sourceRange.end == expectedEnd else {
                    throw returnDiagnostic(.schema, "The returned duplicate does not use the verified replacement edit.", at: old.item)
                }
            } else if old.picture != nil || new.picture != nil {
                throw returnDiagnostic(.schema, "The returned duplicate lost its verified replacement.", at: old.item)
            }
        }
    }

    private static func sameItem(_ old: FCPXMLTimelineItem, _ new: FCPXMLTimelineItem, replacing: Bool) throws -> Bool {
        var rewritten: Set<String> = ["start", "duration", "offset"]
        if replacing { rewritten.formUnion(["ref", "tcStart", "tcFormat"]) }
        guard old.kind == new.kind, old.duration == new.duration, replacing || old.start == new.start,
              old.attributes.filter({ !rewritten.contains($0.key) }) == new.attributes.filter({ !rewritten.contains($0.key) }),
              old.metadata.count == new.metadata.count else { return false }
        return try zip(old.metadata, new.metadata).allSatisfy { a, b in
            let oldRelative = try a.start.map { try $0.subtracting(old.start) }
            let newRelative = try b.start.map { try $0.subtracting(new.start) }
            let timing = Set(["start", "duration"])
            return a.kind == b.kind && a.duration == b.duration && oldRelative == newRelative &&
                a.attributes.filter { !timing.contains($0.key) } == b.attributes.filter { !timing.contains($0.key) }
        }
    }

    private static func connectedAudioRecord(_ audio: FCPXMLConnectedAudio,
                                             in returned: FCPXMLDocument) -> FCPXMLReturnConnectedAudio {
        let reference: String
        switch audio.asset.originalMedia {
        case let .authorizedLocal(original, _), let .requiresRelink(original): reference = original
        }
        let needsRelink = returned.assets[audio.asset.id].flatMap(authorizedURL) == nil
        return FCPXMLReturnConnectedAudio(elementPath: audio.item.elementPath, assetID: audio.asset.id,
            sourceRange: audio.xmlSourceRange, timelineRange: audio.timelineRange, originalReference: reference, needsRelink: needsRelink)
    }

    private static func availableID(_ base: String, reserving ids: inout Set<String>) -> String {
        var id = base
        var suffix = 1
        while !ids.insert(id).inserted {
            suffix += 1
            id = "\(base)-\(suffix)"
        }
        return id
    }

    private static func authorizedURL(_ asset: FCPXMLAsset) -> URL? {
        if case let .authorizedLocal(_, url) = asset.originalMedia { return url }
        return nil
    }

    private static func element(_ name: String, _ attributes: [String: String] = [:]) -> Foundation.XMLElement {
        let result = Foundation.XMLElement(name: name)
        for (key, value) in attributes.sorted(by: { $0.key < $1.key }) {
            result.addAttribute(XMLNode.attribute(withName: key, stringValue: value) as! XMLNode)
        }
        return result
    }

    private static func xmlTime(_ time: RationalTime) -> String {
        time.timescale == 1 ? "\(time.ticks)s" : "\(time.ticks)/\(time.timescale)s"
    }

    private static func report(_ manifest: FCPXMLReturnManifest) -> String {
        var lines = [
            manifest.projectName,
            "FCPXML 1.10 passed the reviewed Apple DTD and exact timeline reparse.",
            "Import this XML as a new project and check the cuts and audio in Final Cut Pro.",
            "Original XML SHA-256 \(manifest.originalXMLSHA256)",
            "Returned XML SHA-256 \(manifest.outputXMLSHA256)"
        ]
        for occurrence in manifest.occurrences {
            let label = occurrence.clipName ?? occurrence.binding.clipInstanceID.uuidString
            let handles = occurrence.binding.handles
            lines.append("\(label) → \(occurrence.replacementMediaURL.lastPathComponent), grade \(occurrence.binding.gradeID.uuidString)")
            lines.append("  Edit \(xmlTime(occurrence.timelineRange.start)) to \(xmlTime(occurrence.timelineRange.end)). Requested handles \(xmlTime(handles.requested)), supplied \(xmlTime(handles.suppliedBefore)) before and \(xmlTime(handles.suppliedAfter)) after.")
            if occurrence.originalTimecode != nil && !occurrence.preservesSourceTimecode {
                lines.append("  Source timecode was retained in the manifest. The replacement MOV has no source timecode track.")
            }
        }
        if !manifest.connectedAudio.isEmpty {
            lines.append("Connected audio retains its original references and timeline anchors.")
        }
        for audio in manifest.connectedAudio where audio.needsRelink {
            lines.append("Relink connected audio for asset \(audio.assetID) in Final Cut Pro.")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
