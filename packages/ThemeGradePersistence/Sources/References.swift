import Foundation
import ImageIO
import ThemeGradeContracts
import UniformTypeIdentifiers

extension ProjectCoordinator {
    static func pngDimensions(_ bytes: Data) throws -> (width: Int, height: Int) {
        guard bytes.count <= 64 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetType(source) == UTType.png.identifier as CFString,
              CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = props[kCGImagePropertyPixelWidth as String] as? Int,
              let height = props[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0, max(width, height) <= 4096,
              (props[kCGImagePropertyOrientation as String] as? Int ?? 1) == 1,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            throw PersistenceError.invalid("Expected a bounded, orientation-normalized PNG preview")
        }
        return (width, height)
    }

    /// How many references a project keeps (N26). The first one drives the match.
    public static let referenceLimit = 6

    public func setReferenceSelection(projectID: UUID, expectedRevision: Int64, references: [ReferenceInput],
                                      commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        guard references.count <= Self.referenceLimit, Set(references.map(\.id)).count == references.count else {
            throw PersistenceError.invalid("Choose up to six different reference frames.")
        }
        let items: [[String: WireValue]] = try references.map { item in
            try Self.validateID(item.id)
            try Self.validateID(item.sourceAssetID)
            let geometry = try Self.pngDimensions(item.imagePNG)
            guard geometry.width == item.width, geometry.height == item.height,
                  !item.facets.isEmpty, Set(item.facets).count == item.facets.count,
                  item.facets.allSatisfy({ ReferenceFacet(rawValue: $0) != nil }),
                  (0...1).contains(item.strength) else {
                throw PersistenceError.invalid("Invalid reference options, dimensions or unsupported facet")
            }
            return [
                "reference_id": .uuid(item.id), "source_asset_id": .uuid(item.sourceAssetID),
                "image_sha256": .string(ContentDigest.sha256(item.imagePNG)),
                "width": .int(Int64(item.width)), "height": .int(Int64(item.height)),
                "sample_index": item.sampleIndex.map { .int(Int64($0)) } ?? .null,
                "options": .object(["allowed_facets": .array(item.facets.map(WireValue.string)),
                                    "strength": .number(item.strength)])
            ]
        }
        return try mutation(commandID: commandID, type: "SetReferenceSelection", projectID: projectID,
                            expectedRevision: expectedRevision,
                            payload: ["selected_references": .array(items.map(WireValue.object))]) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            var manifestItems: [WireValue] = []
            var dependencies: [String] = []
            for (input, fields) in zip(references, items) {
                _ = try required("""
                    SELECT source_asset_id FROM reference_asset_members WHERE project_id=? AND source_asset_id=?
                    """, [.uuid(projectID), .uuid(input.sourceAssetID)], label: "Reference source in this project")
                let asset = try self.asset(id: input.sourceAssetID)
                let image = try register(input.imagePNG, mediaType: "image/png", role: "reference", at: now)
                let sampleTime: WireValue
                if asset.mediaKind == .video {
                    guard let frameIndexDigest = asset.frameIndexDigest, let selected = input.sampleIndex else {
                        throw PersistenceError.invalid("A video reference requires an exact presentation frame")
                    }
                    let times = try CanonicalJSON.decode(IndexedPresentationTimes.self, from: artifact(digest: frameIndexDigest))
                    guard times.samples.indices.contains(selected) else {
                        throw PersistenceError.invalid("Video reference sample is outside the authorized frame index")
                    }
                    sampleTime = try WireValue.encode(times.samples[selected].pts)
                    dependencies.append(frameIndexDigest)
                } else {
                    guard input.sampleIndex == nil else { throw PersistenceError.invalid("Still references have no video sample index") }
                    sampleTime = .null
                }
                let provenance: [String: WireValue] = [
                    "origin": "manual_reference", "source_sha256": .string(asset.sha256),
                    "media_kind": .string(asset.mediaKind.rawValue),
                    "interpretation_digest": .string(asset.probeDigest), "source_profile_id": .string(asset.profile.rawValue),
                    "source_time": sampleTime, "frame_index_digest": .text(asset.frameIndexDigest),
                    "analysis_profile_id": .string(ColorProfile.sRGB.rawValue)
                ]
                manifestItems.append(.object(fields.merging(provenance) { current, _ in current }))
                dependencies.append(contentsOf: [image, asset.probeDigest])
            }
            let selectionID = Self.newID()
            let manifest = try registerJSON([
                "schema_version": "1.0.0", "id": .uuid(selectionID), "project_id": .uuid(projectID),
                "parent_id": .uuid(project.activeReferenceSelectionID), "selected_references": .array(manifestItems),
                "created_at": .string(now)
            ] as [String: WireValue], role: "reference_selection", at: now)
            for dependency in dependencies { try edge(manifest, dependency, role: "reference_input") }
            try db.execute("""
                INSERT INTO reference_selection_versions(id,project_id,parent_id,manifest_sha256,created_at) VALUES(?,?,?,?,?)
                """, [.uuid(selectionID), .uuid(projectID), .uuid(project.activeReferenceSelectionID), .text(manifest), .text(now)])
            for input in references {
                try db.execute("""
                    INSERT INTO reference_selection_members(selection_version_id,project_id,reference_id,source_asset_id) VALUES(?,?,?,?)
                    """, [.uuid(selectionID), .uuid(projectID), .uuid(input.id), .uuid(input.sourceAssetID)])
            }
            try db.execute("UPDATE projects SET active_reference_selection_version_id=? WHERE id=?",
                           [.uuid(selectionID), .uuid(projectID)])
            return Mutation(bindings: ["reference_selection": selectionID], semantic: true)
        }
    }

    public func referenceSelection(projectID: UUID) throws -> [SelectedReferenceRecord] {
        try locked {
            guard let id = try project(id: projectID).activeReferenceSelectionID else { return [] }
            return try referenceSelection(projectID: projectID, versionID: id)
        }
    }

    public func referenceSelection(projectID: UUID, versionID: UUID) throws -> [SelectedReferenceRecord] {
        try locked {
            let row = try required("SELECT manifest_sha256 FROM reference_selection_versions WHERE id=? AND project_id=?",
                                   [.uuid(versionID), .uuid(projectID)], label: "Reference selection version")
            let manifest = try jsonArtifact(row.text("manifest_sha256"))
            guard let list = manifest.objectValue?["selected_references"]?.arrayValue else {
                throw PersistenceError.corrupt("Invalid reference selection manifest")
            }
            return try list.map { item in
                guard let facts = item.objectValue, let id = facts["reference_id"]?.uuidValue,
                      let assetID = facts["source_asset_id"]?.uuidValue, let image = facts["image_sha256"]?.stringValue,
                      let width = facts["width"]?.intValue, let height = facts["height"]?.intValue,
                      let options = facts["options"]?.objectValue, let facets = options["allowed_facets"]?.arrayValue,
                      let strength = options["strength"]?.doubleValue,
                      let mediaKind = facts["media_kind"]?.stringValue.flatMap(MediaKind.init(rawValue:)) else {
                    throw PersistenceError.corrupt("Invalid reference selection member")
                }
                _ = try required("""
                    SELECT reference_id FROM reference_selection_members WHERE project_id=? AND selection_version_id=?
                        AND reference_id=? AND source_asset_id=?
                    """, [.uuid(projectID), .uuid(versionID), .uuid(id), .uuid(assetID)], label: "Reference selection membership")
                let time: RationalTime?
                if let sourceTime = facts["source_time"], sourceTime.objectValue != nil {
                    time = try CanonicalJSON.decode(RationalTime.self, from: CanonicalJSON.encode(sourceTime))
                } else {
                    time = nil
                }
                return SelectedReferenceRecord(id: id, sourceAssetID: assetID, imageDigest: image, width: Int(width),
                                               height: Int(height), facets: facets.compactMap(\.stringValue), strength: strength,
                                               mediaKind: mediaKind, sampleIndex: facts["sample_index"]?.intValue.map(Int.init),
                                               sourceTime: time, frameIndexDigest: facts["frame_index_digest"]?.stringValue)
            }
        }
    }

    func verifyStoredReferenceSelection(versionID: UUID, projectID: UUID) throws {
        let row = try required("""
            SELECT manifest_sha256,parent_id,created_at FROM reference_selection_versions WHERE id=? AND project_id=?
            """, [.uuid(versionID), .uuid(projectID)], label: "Reference selection version")
        let digest = try row.text("manifest_sha256")
        let manifest = try jsonArtifact(digest).objectValue
        let selections = try referenceSelection(projectID: projectID, versionID: versionID)
        let members = try db.query("""
            SELECT reference_id FROM reference_selection_members WHERE selection_version_id=? AND project_id=?
            """, [.uuid(versionID), .uuid(projectID)])
        guard manifest?["schema_version"]?.stringValue == "1.0.0", manifest?["id"]?.uuidValue == versionID,
              manifest?["project_id"]?.uuidValue == projectID, manifest?["parent_id"]?.uuidValue == row["parent_id"].id,
              manifest?["created_at"]?.stringValue == (try row.text("created_at")),
              selections.count <= 3, Set(selections.map(\.id)).count == selections.count,
              try Set(members.map { try $0.id("reference_id") }) == Set(selections.map(\.id)),
              let items = manifest?["selected_references"]?.arrayValue else {
            throw PersistenceError.corrupt("Reference selection manifest does not bind its stored membership")
        }
        var verifiedVideoTimes: [UUID: [RationalTime]] = [:]
        for (item, selection) in zip(items, selections) {
            let asset = try asset(id: selection.sourceAssetID)
            let dimensions = try Self.pngDimensions(artifact(digest: selection.imageDigest))
            let facts = item.objectValue
            guard facts?["origin"]?.stringValue == "manual_reference",
                  facts?["source_sha256"]?.stringValue == asset.sha256, selection.mediaKind == asset.mediaKind,
                  facts?["interpretation_digest"]?.stringValue == asset.probeDigest,
                  facts?["source_profile_id"]?.stringValue == asset.profile.rawValue,
                  facts?["analysis_profile_id"]?.stringValue == ColorProfile.sRGB.rawValue,
                  selection.width == dimensions.width, selection.height == dimensions.height,
                  !selection.facets.isEmpty, Set(selection.facets).count == selection.facets.count,
                  facts?["options"]?.objectValue?["allowed_facets"]?.arrayValue?.count == selection.facets.count,
                  selection.facets.allSatisfy({ ReferenceFacet(rawValue: $0) != nil }), (0...1).contains(selection.strength) else {
                throw PersistenceError.corrupt("Reference selection does not bind its source, image or options")
            }
            try requireGradeEdge(digest, selection.imageDigest, role: "reference_input")
            try requireGradeEdge(digest, asset.probeDigest, role: "reference_input")
            if asset.mediaKind == .video {
                guard let index = asset.frameIndexDigest, let range = asset.sourceRange,
                      index == selection.frameIndexDigest, let sample = selection.sampleIndex else {
                    throw PersistenceError.corrupt("Portable video reference is missing its exact source sample")
                }
                let times: [RationalTime]
                if let cached = verifiedVideoTimes[asset.id] {
                    times = cached
                } else {
                    times = try Self.verifyFrameIndex(artifact(digest: index), sourceRange: range)
                    verifiedVideoTimes[asset.id] = times
                }
                guard times.indices.contains(sample), times[sample] == selection.sourceTime else {
                    throw PersistenceError.corrupt("Portable video reference does not bind its presentation timestamp")
                }
                try requireGradeEdge(digest, index, role: "reference_input")
            } else {
                guard case .null? = facts?["frame_index_digest"], case .null? = facts?["sample_index"],
                      case .null? = facts?["source_time"] else {
                    throw PersistenceError.corrupt("Still reference selection has a video sample identity")
                }
            }
        }
    }
}
