import Foundation
import ThemeGradeContracts

public struct ShotRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceAssetID: UUID
    public let range: RationalRange
    public let segmentationDigest: String
}

package struct PreparedVideoImport: Sendable {
    package let asset: VideoAssetInput
    package var frameIndexDigest: String { verified.frameIndexDigest }
    fileprivate let verified: PreparedVideoAsset
}

struct PreparedVideoAsset: Sendable {
    let sourceDigest: String
    let sourceLength: Int64
    let bookmark: Data
    let frameIndexBytes: Data
    let frameIndexDigest: String
    let range: RationalRange
    let manifest: [String: WireValue]
}

extension ProjectCoordinator {
    private static let allowedVideoCodecs: Set<String> = [
        "avc1", "h264", "H.264", "apcn", "apch", "prores422", "prores422hq", "ProRes 422", "ProRes 422 HQ",
        "hvc1", "hev1", "hevc", "HEVC", "prores422proxy", "prores422lt", "prores4444", "prores4444xq"
    ]

    private static let colorFormatEvent = "SetVideoColorFormat"

    /// Saves which format a video's colours are restored from. The grade, its versions and the file stay as they are.
    @discardableResult
    public func setVideoColorFormat(projectID: UUID, expectedRevision: Int64, clipID: UUID, format: String,
                                    commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try Self.validateColorFormat(format)
        return try mutation(commandID: commandID, type: Self.colorFormatEvent, projectID: projectID,
                            expectedRevision: expectedRevision,
                            payload: ["clip_instance_id": .uuid(clipID), "color_format": .string(format)]) { _, now in
            let clip = try requireClip(clipID, projectID: projectID)
            let source = try asset(id: clip.sourceAssetID)
            guard source.mediaKind == .video else { throw PersistenceError.invalid("Only a video has a colour format") }
            let choice = try registerJSON([
                "schema_version": "1.0.0", "kind": "video_color_format", "source_asset_id": .uuid(source.id),
                "clip_instance_id": .uuid(clipID), "color_format": .string(format)
            ] as [String: WireValue], role: "video_color_format", at: now)
            return Mutation(bindings: ["clip": clipID, "source_asset": source.id],
                            semantic: source.colorFormat != format || !source.hasChosenColorFormat, projectEvent: (Self.newID(), choice))
        }
    }

    /// The last choice made for a video. It is kept with the project's history, so it also travels with a shared project.
    func chosenVideoColorFormat(assetID: UUID) throws -> String? {
        for event in try db.query("""
            SELECT payload_sha256 FROM project_events WHERE event_type=? AND semantic_change=1
              AND project_id IN (SELECT project_id FROM clip_instances WHERE source_asset_id=?)
            ORDER BY project_revision DESC,created_at DESC,id DESC
            """, [.text(Self.colorFormatEvent), .uuid(assetID)]) {
            guard let choice = try jsonArtifact(event.text("payload_sha256")).objectValue,
                  choice["source_asset_id"]?.uuidValue == assetID else { continue }
            guard let format = choice["color_format"]?.stringValue else { throw PersistenceError.corrupt("Invalid saved colour format") }
            return format
        }
        return nil
    }

    private static func validateColorFormat(_ format: String) throws {
        guard (1...40).contains(format.utf8.count),
              format.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
            throw PersistenceError.invalid("Invalid colour format")
        }
    }

    public func importVideo(projectID: UUID, expectedRevision: Int64, asset input: VideoAssetInput, recipe: RecipeV1,
                            commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try importVideo(projectID: projectID, expectedRevision: expectedRevision, prepared: prepareVideoImport(input),
                        recipe: recipe, commandID: commandID)
    }

    package func prepareVideoImport(_ input: VideoAssetInput) throws -> PreparedVideoImport {
        PreparedVideoImport(asset: input, verified: try prepareVideoAsset(input))
    }

    package func importVideo(projectID: UUID, expectedRevision: Int64, prepared result: PreparedVideoImport,
                             recipe: RecipeV1, commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let input = result.asset
        let prepared = result.verified
        try Self.validateID(input.id)
        try Self.validateID(input.clipID)
        try recipe.validated()
        guard recipe.sourceAssetID == input.id, recipe.clipInstanceID == input.clipID,
              recipe.inputProfileID == input.profile, recipe.globalOps == .identity, recipe.globalLUT == nil,
              recipe.globalKeyframes.isEmpty else {
            throw PersistenceError.invalid("Video import requires an identity recipe for the declared occurrence")
        }
        return try mutation(commandID: commandID, type: "ImportAsset", projectID: projectID, expectedRevision: expectedRevision,
                            payload: ["source_asset_id": .uuid(input.id), "clip_instance_id": .uuid(input.clipID),
                                      "import_manifest": .object(prepared.manifest), "location": .string(input.url.absoluteString),
                                      "recipe": WireValue.encode(recipe)]) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            try registerVideoSource(input.id, prepared: prepared, at: now)
            try insertInitialVideoShot(sourceID: input.id, prepared: prepared, at: now)
            let occurrence = try insertVideoOccurrence(project: project, recipe: recipe, sourceRange: prepared.range,
                                                       indexDigest: prepared.frameIndexDigest, at: now)
            return Mutation(bindings: ["clip": input.clipID, "source_asset": input.id, "grade": occurrence.gradeID], semantic: true)
        }
    }

    func insertInitialVideoShot(sourceID: UUID, prepared: PreparedVideoAsset,
                                occurrenceRange: RationalRange? = nil, at now: String) throws {
        let range = occurrenceRange ?? prepared.range
        let interval = try Self.indexedRange(range)
        let indexDigest = prepared.frameIndexDigest
        let shotMap = try registerJSON(["schema_version": "1.0.0", "kind": "initial",
                                       "source_range": try WireValue.encode(range),
                                       "frame_index_digest": .string(indexDigest)] as [String: WireValue],
                                      role: "shot_segmentation", at: now)
        try edge(shotMap, indexDigest, role: "frame_index")
        guard try db.query("SELECT 1 FROM shots WHERE source_asset_id=? AND segmentation_sha256=? LIMIT 1",
                           [.uuid(sourceID), .text(shotMap)]).isEmpty else { return }
        try db.execute("INSERT INTO shots(id,source_asset_id,start_ticks,end_ticks,timescale,segmentation_sha256) VALUES(?,?,?,?,?,?)",
                       [.uuid(Self.newID()), .uuid(sourceID), .int(interval.start), .int(interval.end),
                        .int(interval.scale), .text(shotMap)])
    }

    func insertVideoOccurrence(project: ProjectRecord, recipe: RecipeV1, sourceRange: RationalRange,
                               indexDigest: String, at now: String) throws -> (mappingID: UUID, gradeID: UUID) {
        let mappingID = Self.newID()
        let gradeID = Self.newID()
        let interval = try Self.indexedRange(sourceRange)
        let mapping = try registerJSON(["schema_version": "1.0.0", "kind": "video",
                                       "source_range": try WireValue.encode(sourceRange), "frame_index_digest": .string(indexDigest),
                                       "rate": .object(["numerator": "1", "denominator": "1"])] as [String: WireValue],
                                      role: "clip_mapping", at: now)
        try edge(mapping, indexDigest, role: "frame_index")
        try db.execute("INSERT INTO clip_instances(id,project_id,source_asset_id,created_at) VALUES(?,?,?,?)",
                       [.uuid(recipe.clipInstanceID), .uuid(project.id), .uuid(recipe.sourceAssetID), .text(now)])
        try db.execute("""
            INSERT INTO clip_mapping_versions(id,clip_instance_id,source_start_ticks,source_end_ticks,source_timescale,mapping_sha256,created_at)
            VALUES(?,?,?,?,?,?,?)
            """, [.uuid(mappingID), .uuid(recipe.clipInstanceID), .int(interval.start), .int(interval.end),
                  .int(interval.scale), .text(mapping), .text(now)])
        try insertGrade(id: gradeID, parentID: nil, mappingID: mappingID, project: project, recipe: recipe,
                        provenance: "import_identity", label: "Original video", now: now)
        try db.execute("UPDATE clip_instances SET current_mapping_version_id=?,working_grade_version_id=? WHERE id=?",
                       [.uuid(mappingID), .uuid(gradeID), .uuid(recipe.clipInstanceID)])
        return (mappingID, gradeID)
    }

    public func importReferenceVideo(projectID: UUID, expectedRevision: Int64, asset: VideoAssetInput,
                                     commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try Self.validateID(asset.id)
        let prepared = try prepareVideoAsset(asset)
        return try mutation(commandID: commandID, type: "ImportReferenceAsset", projectID: projectID,
                            expectedRevision: expectedRevision,
                            payload: ["source_asset_id": .uuid(asset.id), "import_manifest": .object(prepared.manifest),
                                      "location": .string(asset.url.absoluteString)]) { _, now in
            try registerVideoSource(asset.id, prepared: prepared, at: now, reuse: true)
            try db.execute("INSERT OR IGNORE INTO reference_asset_members(project_id,source_asset_id,imported_at) VALUES(?,?,?)",
                           [.uuid(projectID), .uuid(asset.id), .text(now)])
            return Mutation(bindings: ["source_asset": asset.id])
        }
    }

    func prepareVideoAsset(_ input: VideoAssetInput) throws -> PreparedVideoAsset {
        let geometrySupported = input.width > 0 && input.height > 0 &&
            ((input.width <= 4096 && input.height <= 2160) || (input.width <= 2160 && input.height <= 4096))
        guard geometrySupported, [8, 10, 12].contains(input.bitDepth), (1...8).contains(input.orientation),
              input.profile == .rec709, Self.allowedVideoCodecs.contains(input.codec),
              !input.frameIndex.isEmpty, input.frameIndex.count <= 64 * 1024 * 1024 else {
            throw PersistenceError.invalid("This video’s codec, size or frame list isn’t supported")
        }
        try Self.validateColorFormat(input.colorFormat)
        let range = try RationalRange(start: input.sourceStart, end: input.sourceEnd)
        let interval = try Self.indexedRange(range)
        let duration = interval.end.subtractingReportingOverflow(interval.start)
        guard !duration.overflow, duration.partialValue <= 1800 * interval.scale else {
            throw PersistenceError.invalid("Video is longer than 30 source minutes")
        }
        let indexed = try CanonicalJSON.canonicalize(input.frameIndex)
        try Self.verifyFrameIndex(indexed, sourceRange: range)
        let indexDigest = ContentDigest.sha256(indexed)
        let checked = try fingerprintFile(input.url)
        guard checked.length > 0 else { throw PersistenceError.invalid("Empty video source") }
        guard input.expectedSourceDigest.map({ $0 == checked.digest }) ?? true,
              input.expectedByteLength.map({ $0 == checked.length }) ?? true else {
            throw PersistenceError.conflict("Video changed since native media probing")
        }
        let bookmark = try bookmarkForSource(input.url)
        var manifest: [String: WireValue] = [
            "schema_version": "1.0.0", "source_sha256": .string(checked.digest), "byte_length": .string(String(checked.length)),
            "media_kind": "video", "name": .string(input.url.lastPathComponent), "container": .text(input.typeIdentifier),
            "codec": .string(input.codec), "bit_depth": .int(Int64(input.bitDepth)),
            "width": .int(Int64(input.width)), "height": .int(Int64(input.height)), "orientation": .int(Int64(input.orientation)),
            "source_profile_id": .string(input.profile.rawValue), "profile_provenance": "verified_media",
            "frame_index_sha256": .string(indexDigest), "source_range": try WireValue.encode(range)
        ]
        if input.colorFormat != AssetRecord.ordinaryColorFormat { manifest["color_format"] = .string(input.colorFormat) }
        try Self.bindDevelopment(input.development, to: &manifest)
        return PreparedVideoAsset(sourceDigest: checked.digest, sourceLength: checked.length, bookmark: bookmark,
                                  frameIndexBytes: indexed, frameIndexDigest: indexDigest, range: range, manifest: manifest)
    }

    func registerVideoSource(_ id: UUID, prepared: PreparedVideoAsset, at time: String, reuse: Bool = false) throws {
        _ = try register(prepared.frameIndexBytes, mediaType: "application/json", role: "frame_index", at: time)
        let probe = try registerJSON(prepared.manifest, role: "import_manifest", at: time)
        try edge(probe, prepared.frameIndexDigest, role: "frame_index")
        if let row = try db.query("SELECT * FROM source_assets WHERE id=?", [.uuid(id)]).first {
            guard reuse, try row.text("media_kind") == "video", try row.text("source_sha256") == prepared.sourceDigest,
                  try row.int("byte_length") == prepared.sourceLength, try row.text("probe_sha256") == probe else {
                throw PersistenceError.conflict("The source identifier is already bound to different media")
            }
        } else {
            try db.execute("""
                INSERT INTO source_assets(id,source_sha256,media_kind,byte_length,probe_sha256,created_at) VALUES(?,?,'video',?,?,?)
                """, [.uuid(id), .text(prepared.sourceDigest), .int(prepared.sourceLength), .text(probe), .text(time)])
        }
        try insertLocator(assetID: id, digest: prepared.sourceDigest, bookmark: prepared.bookmark, at: time)
    }

    @discardableResult
    static func verifyFrameIndex(_ data: Data, sourceRange: RationalRange) throws -> [RationalTime] {
        struct Index: Decodable {
            struct Sample: Decodable {
                let sampleIndex: Int
                let pts: RationalTime
                let duration: RationalTime
                let decodeSampleReference: Int
                let isSyncSample: Bool

                enum CodingKeys: String, CodingKey {
                    case sampleIndex = "sample_index", pts, duration
                    case decodeSampleReference = "decode_sample_reference", isSyncSample = "is_sync_sample"
                }
            }

            let schemaVersion: String
            let samples: [Sample]

            enum CodingKeys: String, CodingKey { case schemaVersion = "schema_version", samples }
        }

        let index = try CanonicalJSON.decode(Index.self, from: data)
        guard index.schemaVersion == "1.0.0", !index.samples.isEmpty, index.samples.count <= 110_000,
              index.samples.first?.pts == sourceRange.start else {
            throw PersistenceError.invalid("Frame index begins outside the declared presentation range")
        }
        let zero = try RationalTime(ticks: 0, timescale: 1)
        var previousPTS: RationalTime?
        var lastEnd: RationalTime?
        var refs = Set<Int>()
        for (offset, sample) in index.samples.enumerated() {
            guard sample.sampleIndex == offset, sample.duration > zero,
                  sample.decodeSampleReference >= 0, sample.decodeSampleReference < index.samples.count,
                  refs.insert(sample.decodeSampleReference).inserted,
                  previousPTS.map({ $0 < sample.pts }) ?? true,
                  lastEnd.map({ $0 == sample.pts }) ?? true else {
                throw PersistenceError.invalid("Frame index has invalid presentation or decode ordering")
            }
            let scales = try commonTimeScale(sample.pts, sample.duration)
            let end = scales.first.addingReportingOverflow(scales.second)
            guard !end.overflow else { throw PersistenceError.invalid("Frame end exceeds the indexed time representation") }
            lastEnd = try RationalTime(ticks: end.partialValue, timescale: Int32(scales.scale))
            previousPTS = sample.pts
        }
        guard lastEnd == sourceRange.end else {
            throw PersistenceError.invalid("Frame index ends outside the declared presentation range")
        }
        return index.samples.map(\.pts)
    }

    public func clipSourceRange(clipID: UUID) throws -> RationalRange {
        try locked {
            let row = try required("""
                SELECT m.source_start_ticks,m.source_end_ticks,m.source_timescale FROM clip_instances c
                JOIN projects p ON p.id=c.project_id
                JOIN clip_mapping_versions m ON m.id=c.current_mapping_version_id AND m.clip_instance_id=c.id
                WHERE c.id=? AND p.deleted_at IS NULL
                """, [.uuid(clipID)], label: "Current clip source range")
            return try RationalRange(start: RationalTime(ticks: row.int("source_start_ticks"), timescale: Int32(row.int("source_timescale"))),
                                     end: RationalTime(ticks: row.int("source_end_ticks"), timescale: Int32(row.int("source_timescale"))))
        }
    }

    static func indexedRange(_ range: RationalRange) throws -> (start: Int64, end: Int64, scale: Int64) {
        let shared = try commonTimeScale(range.start, range.end)
        return (shared.first, shared.second, shared.scale)
    }

    private static func commonTimeScale(_ first: RationalTime, _ second: RationalTime) throws
    -> (first: Int64, second: Int64, scale: Int64) {
        let a = Int64(first.timescale)
        let b = Int64(second.timescale)
        var x = a
        var y = b
        while y != 0 { (x, y) = (y, x % y) }
        let scale = a / x * b
        let start = first.ticks.multipliedReportingOverflow(by: scale / a)
        let end = second.ticks.multipliedReportingOverflow(by: scale / b)
        guard scale <= Int64(Int32.max), !start.overflow, !end.overflow else {
            throw PersistenceError.invalid("Source range cannot be indexed exactly")
        }
        return (start.partialValue, end.partialValue, scale)
    }

    public func shots(assetID: UUID) throws -> [ShotRecord] {
        try locked {
            try db.query("SELECT * FROM shots WHERE source_asset_id=?", [.uuid(assetID)]).map { row in
                let scale = try Int32(row.int("timescale"))
                let range = try RationalRange(start: RationalTime(ticks: row.int("start_ticks"), timescale: scale),
                                              end: RationalTime(ticks: row.int("end_ticks"), timescale: scale))
                return try ShotRecord(id: row.id("id"), sourceAssetID: assetID, range: range,
                                      segmentationDigest: row.text("segmentation_sha256"))
            }.sorted { $0.range.start < $1.range.start }
        }
    }

    public func recordInstruction(projectID: UUID, expectedRevision: Int64, clipID: UUID, text: String,
                                  scope: FeedbackScope = .shot, commandID: UUID = UUIDv7.make(),
                                  region: (maskRevisionDigest: String, sourceRange: RationalRange)? = nil) throws -> CommandReceipt {
        let text = text.precomposedStringWithCanonicalMapping
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 16000,
              (scope == .region) == (region != nil) else {
            throw PersistenceError.invalid("Instruction or scope is not supported")
        }
        let feedback: [String: WireValue] = [
            "schema_version": "1.0.0", "kind": "user_utterance", "text": .string(text), "context_id": .null
        ]
        var payload: [String: WireValue] = ["clip_instance_id": .uuid(clipID), "scope": .string(scope.rawValue),
                                            "feedback": .object(feedback)]
        if let region {
            payload["mask_revision_digest"] = .string(region.maskRevisionDigest)
            payload["source_range"] = try WireValue.encode(region.sourceRange)
        }
        return try mutation(commandID: commandID, type: "RecordFeedback", projectID: projectID,
                            expectedRevision: expectedRevision, payload: payload) {
            project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            let clip = try requireClip(clipID, projectID: projectID)
            let regionBinding = try region.map {
                let mask = try authenticatedRegionMask(clip: clip, digest: $0.maskRevisionDigest, range: $0.sourceRange)
                return (id: mask.regionID, range: $0.sourceRange)
            }
            let event = try insertFeedback(kind: "user_utterance", scope: scope, project: project, clipID: clipID,
                                           gradeID: clip.workingGradeID, payload: feedback, now: now, region: regionBinding)
            return Mutation(bindings: ["clip": clipID, "feedback": event], semantic: true)
        }
    }
}
