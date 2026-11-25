import Foundation
import ThemeGradeContracts
import ThemeGradeFCPXML
import ThemeGradeMedia

public struct ImportedFCPXMLTimeline: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let timelineRange: RationalRange
        public let elementPath: String
        public let xmlAssetID: String?
        public let clipInstanceID: UUID?
        public let mappingVersionID: UUID?
        public let nativeSourceRange: RationalRange?

        enum CodingKeys: String, CodingKey {
            case timelineRange = "timeline_range", elementPath = "element_path", xmlAssetID = "xml_asset_id"
            case clipInstanceID = "clip_instance_id", mappingVersionID = "mapping_version_id", nativeSourceRange = "native_source_range"
        }
    }

    public let schemaVersion: String
    public let originalXMLSHA256: String
    public let validatedDTDSHA256: String
    public let duration: RationalTime
    public let hasConnectedAudio: Bool
    public let items: [Item]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", originalXMLSHA256 = "original_xml_sha256"
        case validatedDTDSHA256 = "validated_dtd_sha256", duration, hasConnectedAudio = "has_connected_audio", items
    }
}

extension ProjectCoordinator {
    /// Installs the frozen picture occurrences and untouched source XML in one project mutation.
    public func importFCPXMLTimeline(projectID: UUID, expectedRevision: Int64, timeline: FCPXMLTimeline,
                                     commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        guard let dtd = timeline.document.validatedDTDSHA256,
              ContentDigest.sha256(timeline.document.originalXML) == timeline.originalXMLSHA256,
              !timeline.pictureSources.isEmpty else {
            throw PersistenceError.invalid("Use a schema-validated Final Cut timeline with native picture evidence.")
        }

        var preparedByXMLID: [String: PreparedVideoAsset] = [:]
        for (xmlID, evidence) in timeline.pictureSources.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard let asset = timeline.document.assets[xmlID],
                  case let .authorizedLocal(_, url) = asset.originalMedia,
                  let source = evidence.nativeSource, source.url == url,
                  source.sha256 == evidence.sourceSHA256, source.frameIndex == evidence.frameIndex else {
                throw PersistenceError.invalid("Final Cut picture \(xmlID) lacks verified native media.")
            }
            let coverage = source.frameIndex.coverage
            let input = try VideoAssetInput(url: url, width: source.orientedWidth, height: source.orientedHeight,
                sourceStart: RationalTime(coverage.start), sourceEnd: RationalTime(coverage.end),
                frameIndex: CanonicalJSON.encode(source.frameIndex), codec: source.codec, bitDepth: source.bitDepth,
                orientation: source.orientation, expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
            preparedByXMLID[xmlID] = try prepareVideoAsset(input)
        }

        let selections = try timeline.spine.compactMap { item -> WireValue? in
            guard let picture = item.picture else { return nil }
            try Self.validateID(picture.clipInstanceID)
            return try .object(["clip_instance_id": .uuid(picture.clipInstanceID), "xml_asset_id": .string(picture.assetID),
                                "source_range": WireValue.encode(picture.sourceRange)])
        }
        return try mutation(commandID: commandID, type: "ImportFCPXMLTimeline", projectID: projectID,
                            expectedRevision: expectedRevision, payload: [
                                "original_xml_sha256": .string(timeline.originalXMLSHA256), "validated_dtd_sha256": .string(dtd),
                                "picture_occurrences": .array(selections)
                            ]) { project, now in
            guard let project, try db.query("SELECT 1 FROM clip_instances WHERE project_id=? LIMIT 1", [.uuid(projectID)]).isEmpty else {
                throw PersistenceError.conflict("Import a Final Cut timeline into an empty project.")
            }
            var installed: [String: UUID] = [:]
            for (xmlID, prepared) in preparedByXMLID.sorted(by: { $0.key < $1.key }) {
                try Task.checkCancellation()
                let id = Self.newID()
                try registerVideoSource(id, prepared: prepared, at: now)
                try insertInitialVideoShot(sourceID: id, prepared: prepared, at: now)
                installed[xmlID] = id
            }

            var items = [ImportedFCPXMLTimeline.Item]()
            var bindings: [String: UUID] = [:]
            for (position, item) in timeline.spine.enumerated() {
                try Task.checkCancellation()
                var mappingID: UUID?
                if let picture = item.picture {
                    guard let sourceID = installed[picture.assetID], let prepared = preparedByXMLID[picture.assetID] else {
                        throw PersistenceError.corrupt("Final Cut occurrence has no prepared video source.")
                    }
                    let recipe = RecipeV1(sourceAssetID: sourceID, clipInstanceID: picture.clipInstanceID, inputProfileID: .rec709)
                    let saved = try insertVideoOccurrence(project: project, recipe: recipe, sourceRange: picture.sourceRange,
                                                          indexDigest: prepared.frameIndexDigest, at: now)
                    mappingID = saved.mappingID
                    bindings["clip_\(position)"] = picture.clipInstanceID
                }
                items.append(.init(timelineRange: item.timelineRange, elementPath: item.item.elementPath,
                    xmlAssetID: item.picture?.assetID, clipInstanceID: item.picture?.clipInstanceID,
                    mappingVersionID: mappingID, nativeSourceRange: item.picture?.sourceRange))
            }

            let original = try register(timeline.document.originalXML, mediaType: "application/xml", role: "fcpxml_original", at: now)
            let imported = ImportedFCPXMLTimeline(schemaVersion: "1.0.0", originalXMLSHA256: original,
                validatedDTDSHA256: dtd, duration: timeline.duration, hasConnectedAudio: timeline.hasConnectedAudio, items: items)
            let digest = try registerJSON(imported, role: "fcpxml_timeline", at: now)
            try edge(digest, original, role: "original_xml")
            return Mutation(bindings: bindings, semantic: true, projectEvent: (Self.newID(), digest))
        }
    }

    public func importedFCPXMLTimeline(projectID: UUID) throws -> ImportedFCPXMLTimeline? {
        try locked {
            _ = try project(id: projectID)
            let rows = try db.query("SELECT payload_sha256 FROM project_events WHERE project_id=? AND event_type='ImportFCPXMLTimeline'",
                                    [.uuid(projectID)])
            guard let row = rows.first else { return nil }
            guard rows.count == 1 else { throw PersistenceError.corrupt("Duplicate Final Cut timeline imports") }
            return try verifyImportedFCPXMLTimeline(projectID: projectID, digest: row.text("payload_sha256"))
        }
    }

    func verifyStoredFCPXMLImports() throws {
        let events = try db.query("SELECT project_id,payload_sha256 FROM project_events WHERE event_type='ImportFCPXMLTimeline'")
        var projects = Set<UUID>()
        for event in events {
            let projectID = try event.id("project_id")
            guard projects.insert(projectID).inserted else { throw PersistenceError.corrupt("Duplicate Final Cut timeline imports") }
            _ = try verifyImportedFCPXMLTimeline(projectID: projectID, digest: event.text("payload_sha256"))
        }
    }

    private func verifyImportedFCPXMLTimeline(projectID: UUID, digest: String) throws -> ImportedFCPXMLTimeline {
        let saved = try CanonicalJSON.decode(ImportedFCPXMLTimeline.self, from: artifact(digest: digest))
        let links = try db.query("SELECT child_sha256 FROM blob_edges WHERE parent_sha256=? AND role='original_xml'", [.text(digest)])
        guard saved.schemaVersion == "1.0.0", saved.validatedDTDSHA256 == FCPXMLDTD.reviewedSHA256,
              links.count == 1, try links.first?.text("child_sha256") == saved.originalXMLSHA256 else {
            throw PersistenceError.corrupt("Final Cut timeline has invalid original XML provenance")
        }
        _ = try artifact(digest: saved.originalXMLSHA256)
        var expectedStart = try RationalTime(ticks: 0, timescale: 1)
        var uniqueClips = Set<UUID>()
        var sourcesByXMLID: [String: UUID] = [:]
        for item in saved.items {
            guard item.timelineRange.start == expectedStart else {
                throw PersistenceError.corrupt("Final Cut timeline cuts must be contiguous with explicit gaps")
            }
            expectedStart = item.timelineRange.end
            if let clipID = item.clipInstanceID, let mappingID = item.mappingVersionID,
               let sourceRange = item.nativeSourceRange, let xmlID = item.xmlAssetID {
                let clip = try requireClip(clipID, projectID: projectID)
                let recorded = try Self.indexedRange(sourceRange)
                let mapping = try required("""
                    SELECT source_start_ticks,source_end_ticks,source_timescale FROM clip_mapping_versions
                    WHERE id=? AND clip_instance_id=?
                    """, [.uuid(mappingID), .uuid(clipID)], label: "Original Final Cut occurrence mapping")
                guard uniqueClips.insert(clipID).inserted,
                      sourcesByXMLID[xmlID].map({ $0 == clip.sourceAssetID }) ?? true,
                      try mapping.int("source_start_ticks") == recorded.start,
                      try mapping.int("source_end_ticks") == recorded.end,
                      try mapping.int("source_timescale") == recorded.scale else {
                    throw PersistenceError.corrupt("Final Cut timeline occurrence disagrees with its frozen mapping")
                }
                sourcesByXMLID[xmlID] = clip.sourceAssetID
            } else if item.clipInstanceID != nil || item.mappingVersionID != nil || item.nativeSourceRange != nil || item.xmlAssetID != nil {
                throw PersistenceError.corrupt("Final Cut timeline occurrence binding is incomplete")
            }
        }
        guard expectedStart == saved.duration, !uniqueClips.isEmpty else {
            throw PersistenceError.corrupt("Invalid Final Cut timeline extent or picture coverage")
        }
        return saved
    }
}
