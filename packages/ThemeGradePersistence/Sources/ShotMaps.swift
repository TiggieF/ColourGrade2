import Foundation
import ThemeGradeContracts

public struct ShotMapRecord: Equatable, Sendable {
    public let digest: String
    public let cutSamples: [Int]
    public let shots: [ShotRecord]
    public let analysisDigest: String?
}

struct IndexedPresentationTimes: Decodable {
    struct Item: Decodable { let pts: RationalTime }
    let samples: [Item]
}

extension ProjectCoordinator {
    public func setShotMap(projectID: UUID, expectedRevision: Int64, clipID: UUID, cutSamples: [Int],
                           analysisManifest: Data? = nil, commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        guard cutSamples == Array(Set(cutSamples)).sorted(), (analysisManifest?.count ?? 0) <= 8 * 1024 * 1024 else {
            throw PersistenceError.invalid("Shot cuts must be ordered and unique and analysis must fit its byte budget")
        }
        let analysis = try analysisManifest.map(CanonicalJSON.canonicalize)
        let analysisSHA = analysis.map(ContentDigest.sha256)
        return try mutation(commandID: commandID, type: "SetShotMap", projectID: projectID, expectedRevision: expectedRevision,
                            payload: ["clip_instance_id": .uuid(clipID), "cuts": .array(cutSamples.map { .int(Int64($0)) }),
                                      "analysis_sha256": .text(analysisSHA)]) { _, now in
            let clip = try requireClip(clipID, projectID: projectID)
            let asset = try self.asset(id: clip.sourceAssetID)
            guard asset.mediaKind == .video, let indexDigest = asset.frameIndexDigest else {
                throw PersistenceError.invalid("Shot detection is only available for indexed video")
            }
            let range = try clipSourceRange(clipID: clipID)
            let dates = try CanonicalJSON.decode(IndexedPresentationTimes.self, from: artifact(digest: indexDigest)).samples.map(\.pts)
            guard cutSamples.allSatisfy({ $0 > 0 && $0 < dates.count && range.start < dates[$0] && dates[$0] < range.end }) else {
                throw PersistenceError.invalid("A cut falls outside the current occurrence's exact presentation samples")
            }
            if let analysis {
                guard let fields = try JSONDecoder().decode(WireValue.self, from: analysis).objectValue,
                      fields["frame_index_digest"]?.stringValue == indexDigest,
                      fields["cuts"]?.arrayValue?.compactMap({ $0.objectValue?["sample_index"]?.intValue }).map(Int.init) == cutSamples else {
                    throw PersistenceError.conflict("Shot analysis describes another frame index or cut set")
                }
                _ = try register(analysis, mediaType: "application/json", role: "shot_analysis", at: now)
            }
            let boundaries = [range.start] + cutSamples.map { dates[$0] } + [range.end]
            let digest = try registerJSON([
                "schema_version": "1.0.0", "kind": "shot_map", "source_asset_id": .uuid(asset.id),
                "clip_instance_id": .uuid(clipID), "clip_mapping_version_id": .uuid(clip.mappingID),
                "frame_index_digest": .string(indexDigest), "analysis_digest": .text(analysisSHA),
                "cut_sample_indices": .array(cutSamples.map { .int(Int64($0)) }),
                "boundaries": .array(try boundaries.map(WireValue.encode))
            ] as [String: WireValue], role: "shot_map", at: now)
            try edge(digest, indexDigest, role: "frame_index")
            if let analysisSHA { try edge(digest, analysisSHA, role: "shot_analysis") }
            let known = try readShots(assetID: asset.id, digest: digest)
            let firstShot: UUID?
            if known.isEmpty {
                var first: UUID?
                for (start, end) in zip(boundaries, boundaries.dropFirst()) {
                    let shotID = Self.newID()
                    if first == nil { first = shotID }
                    let interval = try Self.indexedRange(RationalRange(start: start, end: end))
                    try db.execute("""
                        INSERT INTO shots(id,source_asset_id,start_ticks,end_ticks,timescale,segmentation_sha256) VALUES(?,?,?,?,?,?)
                        """, [.uuid(shotID), .uuid(asset.id), .int(interval.start), .int(interval.end),
                              .int(interval.scale), .text(digest)])
                }
                firstShot = first
            } else {
                firstShot = known.first?.id
            }
            guard let firstShot else { throw PersistenceError.corrupt("Shot map is missing a first interval") }
            let changed = try currentShotMap(projectID: projectID, clipID: clipID)?.digest != digest
            return Mutation(bindings: ["clip": clipID, "shot_map_anchor": firstShot], semantic: changed)
        }
    }

    public func currentShotMap(projectID: UUID, clipID: UUID) throws -> ShotMapRecord? {
        try locked {
            let clip = try requireClip(clipID, projectID: projectID)
            for event in try db.query("""
                SELECT payload_sha256 FROM project_events WHERE project_id=? AND event_type='SetShotMap'
                ORDER BY project_revision DESC,created_at DESC,id DESC
                """, [.uuid(projectID)]) {
                let receipt = try JSONDecoder().decode(CommandReceipt.self, from: artifact(digest: event.text("payload_sha256")))
                guard receipt.clipID == clipID, let anchor = receipt.bindings["shot_map_anchor"] else { continue }
                let shot = try required("SELECT segmentation_sha256 FROM shots WHERE id=? AND source_asset_id=?",
                                        [.uuid(anchor), .uuid(clip.sourceAssetID)], label: "Shot map anchor")
                let digest = try shot.text("segmentation_sha256")
                guard let map = try jsonArtifact(digest).objectValue,
                      let cuts = map["cut_sample_indices"]?.arrayValue else {
                    throw PersistenceError.corrupt("Invalid saved shot map")
                }
                guard map["clip_mapping_version_id"]?.uuidValue == clip.mappingID else { continue }
                return try ShotMapRecord(digest: digest, cutSamples: cuts.compactMap(\.intValue).map(Int.init),
                                         shots: readShots(assetID: clip.sourceAssetID, digest: digest),
                                         analysisDigest: map["analysis_digest"]?.stringValue)
            }
            return nil
        }
    }

    private func readShots(assetID: UUID, digest: String) throws -> [ShotRecord] {
        try db.query("SELECT * FROM shots WHERE source_asset_id=? AND segmentation_sha256=?",
                     [.uuid(assetID), .text(digest)]).map { row in
            guard let scale = try Int32(exactly: row.int("timescale")) else {
                throw PersistenceError.corrupt("Invalid saved shot timescale")
            }
            let range = try RationalRange(start: RationalTime(ticks: row.int("start_ticks"), timescale: scale),
                                          end: RationalTime(ticks: row.int("end_ticks"), timescale: scale))
            return try ShotRecord(id: row.id("id"), sourceAssetID: assetID, range: range, segmentationDigest: digest)
        }.sorted { $0.range.start < $1.range.start }
    }
}
