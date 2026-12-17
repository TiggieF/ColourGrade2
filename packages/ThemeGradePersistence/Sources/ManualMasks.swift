import Foundation
import ThemeGradeContracts
import ThemeGradeMasks

/// The source and occurrence identity captured with a decoded presentation frame.
public struct ManualMaskFrame: Hashable, Sendable {
    public let clipID: UUID
    public let mappingID: UUID
    public let sourceAssetID: UUID
    public let sourceMediaDigest: String
    public let frameIndexDigest: String
    public let orientation: Int
    public let orientedWidth: Int
    public let orientedHeight: Int
    public let sampleIndex: Int
    public let pts: RationalTime

    public init(clipID: UUID, mappingID: UUID, sourceAssetID: UUID, sourceMediaDigest: String,
                frameIndexDigest: String, orientation: Int, orientedWidth: Int, orientedHeight: Int,
                sampleIndex: Int, pts: RationalTime) {
        self.clipID = clipID
        self.mappingID = mappingID
        self.sourceAssetID = sourceAssetID
        self.sourceMediaDigest = sourceMediaDigest
        self.frameIndexDigest = frameIndexDigest
        self.orientation = orientation
        self.orientedWidth = orientedWidth
        self.orientedHeight = orientedHeight
        self.sampleIndex = sampleIndex
        self.pts = pts
    }
}

public struct SavedManualMask: Identifiable, Sendable {
    public let id: UUID
    public let label: String
    public let manifestDigest: String
    public let reviewState: MaskBundle.ReviewState
    public let featherRadius: Double
    public let sourceRange: RationalRange
    public let previewMapping: MaskPreviewMapping
    public let plane: MaskPlane
    public let correction: ManualMaskCorrection?
}

public struct ManualMaskCorrection: Sendable, Equatable {
    public let regionID: UUID
    public let priorManifestDigest: String

    public init(regionID: UUID, priorManifestDigest: String) {
        self.regionID = regionID
        self.priorManifestDigest = priorManifestDigest
    }
}

public struct MaskRetrackPlan: Sendable {
    public let sourceRange: RationalRange
    public let additionalAnchorManifestDigests: [String]
}

private struct ManualMaskCapture: Codable {
    let schemaVersion: String
    let clipInstanceID: String
    let mappingVersionID: String
    let viewport: [Double]
    let displayBounds: [Double]
    let viewToSource: [Double]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", clipInstanceID = "clip_instance_id"
        case mappingVersionID = "clip_mapping_version_id", viewport
        case displayBounds = "display_bounds", viewToSource = "view_to_source"
    }

    init(frame: ManualMaskFrame, viewport: MaskViewRect, mapping: MaskPreviewMapping) {
        schemaVersion = "1.0.0"
        clipInstanceID = frame.clipID.uuidString.lowercased()
        mappingVersionID = frame.mappingID.uuidString.lowercased()
        self.viewport = [viewport.x, viewport.y, viewport.width, viewport.height]
        let bounds = mapping.displayBounds
        displayBounds = [bounds.x, bounds.y, bounds.width, bounds.height]
        let affine = mapping.viewToSource
        viewToSource = [affine.xx, affine.xy, affine.yx, affine.yy, affine.tx, affine.ty]
    }

    func validatedMapping(frame: ManualMaskFrame) throws -> MaskPreviewMapping {
        guard schemaVersion == "1.0.0", clipInstanceID == frame.clipID.uuidString.lowercased(),
              mappingVersionID == frame.mappingID.uuidString.lowercased(), viewport.count == 4 else {
            throw PersistenceError.corrupt("Invalid manual mask capture identity")
        }
        let bounds = MaskViewRect(x: viewport[0], y: viewport[1], width: viewport[2], height: viewport[3])
        let mapping = try MaskPreviewMapping(aspectFitIn: bounds, orientedSourceWidth: frame.orientedWidth,
                                             orientedSourceHeight: frame.orientedHeight)
        let expected = Self(frame: frame, viewport: bounds, mapping: mapping)
        guard expected.displayBounds == displayBounds, expected.viewToSource == viewToSource else {
            throw PersistenceError.corrupt("Invalid manual mask preview transform")
        }
        return mapping
    }
}

extension ProjectCoordinator {
    /// A still has one presentation sample at the start of its immutable native mapping.
    public func stillMaskFrame(clipID: UUID) throws -> ManualMaskFrame {
        try locked {
            let clip = try clip(id: clipID)
            let asset = try asset(id: clip.sourceAssetID)
            guard asset.mediaKind == .still else {
                throw PersistenceError.invalid("Select a still image to draw a static mask.")
            }
            let timing = try stillMaskTiming(clipID: clipID, mappingID: clip.mappingID)
            return ManualMaskFrame(clipID: clipID, mappingID: clip.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: timing.digest, orientation: asset.orientation,
                orientedWidth: asset.width, orientedHeight: asset.height, sampleIndex: 0, pts: timing.range.start)
        }
    }

    func stillMaskTiming(clipID: UUID, mappingID: UUID) throws -> (digest: String, range: RationalRange) {
        let row = try required("""
            SELECT mapping_sha256,source_start_ticks AS start_ticks,source_end_ticks AS end_ticks,source_timescale AS timescale
            FROM clip_mapping_versions WHERE id=? AND clip_instance_id=?
            """, [.uuid(mappingID), .uuid(clipID)], label: "Still mask mapping")
        let digest = try row.text("mapping_sha256")
        let range = try maskRange(row)
        let mapping = try jsonArtifact(digest).objectValue
        guard mapping?["schema_version"]?.stringValue == "1.0.0", mapping?["kind"]?.stringValue == "still",
              let wire = mapping?["source_range"],
              try CanonicalJSON.decode(RationalRange.self, from: CanonicalJSON.encode(wire)) == range else {
            throw PersistenceError.corrupt("Still mask mapping does not bind its exact source range")
        }
        return (digest, range)
    }

    func maskSourceMetadata(_ asset: AssetRecord, clipID: UUID, mappingID: UUID)
        throws -> (binding: MaskSourceBinding, range: RationalRange) {
        let timing: (digest: String, range: RationalRange)
        if asset.mediaKind == .still {
            timing = try stillMaskTiming(clipID: clipID, mappingID: mappingID)
        } else {
            guard let range = asset.sourceRange, let digest = asset.frameIndexDigest else { throw MaskBundleError.sourceMismatch }
            timing = (digest, range)
        }
        let orientation = try maskOrientationBytes(orientation: asset.orientation, width: asset.width, height: asset.height)
        return (MaskSourceBinding(sourceAssetID: asset.id, sourceMediaDigest: asset.sha256, frameIndexDigest: timing.digest,
                                  orientationTransformDigest: ContentDigest.sha256(orientation)), timing.range)
    }

    /// Stores one native user-drawn region as a proposed, immutable source sample.
    public func saveManualMask(projectID: UUID, expectedRevision: Int64, frame: ManualMaskFrame, label: String,
                               edits: [ManualMaskEdit], viewport: MaskViewRect, featherRadius: Double = 0,
                               correction: ManualMaskCorrection? = nil, previewSourceURL: URL? = nil,
                               commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let anchor = try ManualMaskAnchor(sampleIndex: frame.sampleIndex, edits: edits)
        return try saveMask(projectID: projectID, expectedRevision: expectedRevision, frame: frame, label: label,
                            plane: { try anchor.rasterize(size: $0, featherRadius: featherRadius) }, viewport: viewport,
                            featherRadius: featherRadius, correction: correction, previewSourceURL: previewSourceURL,
                            area: nil, commandID: commandID)
    }

    func saveMask(projectID: UUID, expectedRevision: Int64, frame: ManualMaskFrame, label: String,
                          plane: (MaskRasterSize) throws -> MaskPlane, viewport: MaskViewRect, featherRadius: Double,
                          correction: ManualMaskCorrection?, previewSourceURL: URL?, area: PhotoArea?,
                          commandID: UUID) throws -> CommandReceipt {
        let label = try Self.validatedName(label, max: 120)
        let size = try maskSize(frame)
        let mapping = try MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: frame.orientedWidth,
                                             orientedSourceHeight: frame.orientedHeight)
        let capture = ManualMaskCapture(frame: frame, viewport: viewport, mapping: mapping)
        let captureBytes = try CanonicalJSON.encode(capture)
        let orientationBytes = try maskOrientationBytes(orientation: frame.orientation, width: frame.orientedWidth,
                                                        height: frame.orientedHeight)
        let drawn = try plane(size)
        guard drawn.size == size else { throw MaskRasterError.invalidPlaneLength }
        let coverage = drawn.littleEndianBytes
        guard coverage.contains(where: { $0 != 0 }) else {
            throw PersistenceError.invalid("Draw a mask with visible coverage before saving.")
        }
        let coverageDigest = ContentDigest.sha256(coverage)
        let orientationDigest = ContentDigest.sha256(orientationBytes)
        var payload: [String: WireValue] = [
            "capture_sha256": .string(ContentDigest.sha256(captureBytes)), "source_asset_id": .uuid(frame.sourceAssetID),
            "source_media_digest": .string(frame.sourceMediaDigest), "orientation_transform_digest": .string(orientationDigest),
            "frame_index_digest": .string(frame.frameIndexDigest), "sample_index": .int(Int64(frame.sampleIndex)),
            "pts": try WireValue.encode(frame.pts), "label": .string(label), "mask_blob_sha256": .string(coverageDigest),
            "feather_radius_px": .number(featherRadius)
        ]
        if let correction {
            payload["corrected_region_id"] = .uuid(correction.regionID)
            payload["corrected_manifest_sha256"] = .string(correction.priorManifestDigest)
        }
        let areaFields = try area.map(WireValue.encode)
        if let areaFields { payload["area"] = areaFields }
        return try mutation(commandID: commandID, type: "SaveManualMask", projectID: projectID,
                            expectedRevision: expectedRevision, payload: payload) { _, now in
            let range = try validatedMaskSample(projectID: projectID, frame: frame)
            if let previewSourceURL {
                let identity = try fingerprintFile(previewSourceURL)
                guard identity.digest == frame.sourceMediaDigest else {
                    throw PersistenceError.conflict("The source changed after the drawing preview was loaded.")
                }
            } else {
                _ = try sourceURL(assetID: frame.sourceAssetID)
            }
            let shot = try manualMaskShot(projectID: projectID, frame: frame, range: range)
            let revisionID = Self.newID()
            let trackID: UUID
            let regionID: UUID
            if let correction {
                guard featherRadius == 0,
                      let original = try trackedMasks(projectID: projectID, frame: frame).first(where: {
                          $0.regionID == correction.regionID && $0.manifestDigest == correction.priorManifestDigest
                      }), original.sample(at: frame) != nil, original.bundle.size == size, original.label == label,
                      try required("SELECT shot_id FROM mask_tracks WHERE id=?", [.uuid(original.bundle.maskTrackID)],
                                   label: "Tracking correction shot").id("shot_id") == shot.id else {
                    throw PersistenceError.conflict("The correction must use the same tracked region, source interval and shot.")
                }
                trackID = original.bundle.maskTrackID
                regionID = original.regionID
            } else {
                trackID = Self.newID()
                regionID = Self.newID()
            }
            let confidence = Data(repeating: 255, count: coverage.count)
            let confidenceDigest = try register(confidence, mediaType: "application/octet-stream", role: "mask_confidence", at: now)
            _ = try register(coverage, mediaType: "application/octet-stream", role: "mask_coverage", at: now)
            _ = try register(orientationBytes, mediaType: "application/json", role: "orientation_transform", at: now)
            let captureDigest = try register(captureBytes, mediaType: "application/json", role: "manual_mask_capture", at: now)
            let version = "native_manual_mask_v1"
            let implementation = try registerJSON(["implementation": version, "execution": "native_in_process"],
                                                  role: "mask_implementation", at: now)
            var config: [String: WireValue] = [
                "schema_version": "1.0.0", "maximum_dimension": .int(Int64(MaskRasterSize.maximumDimension)),
                "coverage": "u16le_top_left", "sampling": "texel_centers", "feather": "gaussian_zero_exterior_v1",
                "capture_sha256": .string(captureDigest)
            ]
            if let correction { config["corrected_manifest_sha256"] = .string(correction.priorManifestDigest) }
            // How the area was made, so it can be moved later. The saved coverage alone decides the picture.
            if let areaFields { config["area"] = areaFields }
            let configDigest = try registerJSON(config, role: "mask_adapter_config", at: now)
            let binding = MaskSourceBinding(sourceAssetID: frame.sourceAssetID, sourceMediaDigest: frame.sourceMediaDigest,
                                            frameIndexDigest: frame.frameIndexDigest, orientationTransformDigest: orientationDigest)
            let entry = MaskBundleSample(sampleIndex: frame.sampleIndex, pts: frame.pts, maskBlobSHA256: coverageDigest,
                                         confidenceBlobSHA256: confidenceDigest, frameConfidence: 1, visibility: .visible,
                                         provenance: MaskAnchorProvenance(kind: .manualAnchor, anchorSampleIndices: [frame.sampleIndex],
                                                                          direction: .none, reviewEventID: nil))
            let bundle = try MaskBundle(binding: binding, maskTrackID: trackID, revisionID: revisionID, size: size,
                                        creationMethod: .manual, creationVersion: version, featherRadiusPx: featherRadius,
                                        workerBuildDigest: implementation, adapterConfigDigest: configDigest,
                                        reviewState: .proposed, samples: [entry])
            let manifest = try register(bundle.canonicalBytes(), mediaType: "application/json", role: "mask_bundle", at: now)
            try edge(manifest, coverageDigest, role: "mask_coverage")
            try edge(manifest, confidenceDigest, role: "mask_confidence")
            try edge(manifest, frame.frameIndexDigest, role: "frame_index")
            try edge(manifest, orientationDigest, role: "orientation_transform")
            try edge(manifest, implementation, role: "mask_implementation")
            try edge(manifest, configDigest, role: "mask_adapter_config")
            try edge(manifest, captureDigest, role: "manual_mask_capture")
            try edge(configDigest, captureDigest, role: "manual_mask_capture")

            let span = try Self.indexedRange(range)
            if let correction {
                try edge(manifest, correction.priorManifestDigest, role: "corrected_mask_bundle")
            } else {
                try db.execute("INSERT INTO mask_tracks(id,source_asset_id,shot_id,created_at) VALUES(?,?,?,?)",
                               [.uuid(trackID), .uuid(frame.sourceAssetID), .uuid(shot.id), .text(now)])
            }
            try db.execute("""
                INSERT INTO mask_revisions(id,mask_track_id,manifest_sha256,start_ticks,end_ticks,timescale,created_at)
                VALUES(?,?,?,?,?,?,?)
                """, [.uuid(revisionID), .uuid(trackID), .text(manifest), .int(span.start), .int(span.end),
                      .int(span.scale), .text(now)])
            if correction == nil {
                try db.execute("INSERT INTO regions(id,clip_instance_id,mask_track_id,label) VALUES(?,?,?,?)",
                               [.uuid(regionID), .uuid(frame.clipID), .uuid(trackID), .text(label)])
            }
            return Mutation(bindings: ["clip": frame.clipID, "region": regionID, "mask_revision": revisionID], semantic: true)
        }
    }

    /// Resolve a named lock without loading the mask pixels or looking at a newer revision.
    public func regionLabel(clipID: UUID, lock: AppearanceLockV1) throws -> String? {
        try locked {
            let row = try db.query("""
                SELECT g.label FROM regions g JOIN mask_revisions r ON r.mask_track_id=g.mask_track_id
                WHERE g.clip_instance_id=? AND g.mask_track_id=? AND r.manifest_sha256=?
                """, [.uuid(clipID), .uuid(lock.maskTrackID), .text(lock.maskRevisionDigest)]).first
            return try row?.text("label")
        }
    }

    public func manualMasks(projectID: UUID, frame: ManualMaskFrame) throws -> [SavedManualMask] {
        try locked {
            let asset = try validatedMaskOccurrence(projectID: projectID, frame: frame)
            let rows = try db.query(Self.maskRevisionRows + """
                WHERE g.clip_instance_id=? ORDER BY r.created_at DESC,r.rowid DESC
                """, [.uuid(frame.clipID)])
            let candidates = try rows.filter { try maskRange($0).start == frame.pts }
            guard !candidates.isEmpty else { return [] }
            let range = try validatedMaskSample(frame: frame, asset: asset)
            var masks: [SavedManualMask] = []
            var positionByRegion: [UUID: Int] = [:]
            var anchorByRegion: [UUID: [String]] = [:]
            for row in candidates {
                let bundle = try maskBundle(row)
                guard bundle.creationMethod == .manual else { continue }
                let capture = try maskCapture(row)
                // Drawing context is immutable even if this occurrence is remapped later.
                guard capture.mappingVersionID == frame.mappingID.uuidString.lowercased() else { continue }
                let mask = try readManualMask(row, frame: frame, range: range, capture: capture, bundle: bundle)
                let anchor = [bundle.adapterConfigDigest, mask.plane.sha256]
                if let position = positionByRegion[mask.id] {
                    if mask.reviewState == .approved, masks[position].reviewState != .approved,
                       anchorByRegion[mask.id] == anchor { masks[position] = mask }
                } else {
                    positionByRegion[mask.id] = masks.count
                    anchorByRegion[mask.id] = anchor
                    masks.append(mask)
                }
            }
            return masks
        }
    }

    /// Restricts a correction to the prior tracked range and includes its nearest approved anchors.
    public func planMaskRetrack(projectID: UUID, frame: ManualMaskFrame, regionID: UUID,
                                approvedAnchorDigest: String) throws -> MaskRetrackPlan {
        try locked {
            guard let anchor = try manualMasks(projectID: projectID, frame: frame).first(where: { $0.id == regionID }),
                  anchor.reviewState == .approved, anchor.manifestDigest == approvedAnchorDigest,
                  let correction = anchor.correction,
                  let original = try trackedMasks(projectID: projectID, frame: frame).first(where: {
                      $0.regionID == regionID && $0.manifestDigest == correction.priorManifestDigest
                  }), original.sample(at: frame) != nil else { throw MaskBundleError.reviewRequired }
            let rows = try db.query(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=?",
                                    [.uuid(regionID), .uuid(frame.clipID)])
            var approvedIndices = Set<Int>()
            for row in rows {
                let bundle = try maskBundle(row)
                guard bundle.creationMethod == .manual, bundle.reviewState == .approved, bundle.featherRadiusPx == 0,
                      let sample = bundle.samples.first, original.frameRange.contains(sample.sampleIndex) else { continue }
                approvedIndices.insert(sample.sampleIndex)
            }
            let earlier = approvedIndices.filter { $0 < frame.sampleIndex }.sorted(by: >)
            let later = approvedIndices.filter { frame.sampleIndex < $0 }.sorted()
            func nearest(_ candidates: [Int]) throws -> (Int, String)? {
                for index in candidates {
                    let sample = original.bundle.samples[index - original.frameRange.lowerBound]
                    let candidate = ManualMaskFrame(clipID: frame.clipID, mappingID: frame.mappingID,
                        sourceAssetID: frame.sourceAssetID, sourceMediaDigest: frame.sourceMediaDigest,
                        frameIndexDigest: frame.frameIndexDigest, orientation: frame.orientation,
                        orientedWidth: frame.orientedWidth, orientedHeight: frame.orientedHeight, sampleIndex: index, pts: sample.pts)
                    if let mask = try manualMasks(projectID: projectID, frame: candidate).first(where: { $0.id == regionID }),
                       mask.reviewState == .approved, mask.featherRadius == 0 { return (index, mask.manifestDigest) }
                }
                return nil
            }
            let first = try nearest(earlier)
            let last = try nearest(later)
            let start = first?.0 ?? original.frameRange.lowerBound
            let end = last.map { $0.0 + 1 } ?? original.frameRange.upperBound
            guard end - start >= 2 else { throw MaskBundleError.invalidReview }
            return try MaskRetrackPlan(sourceRange: original.sourceRange(for: start..<end),
                                       additionalAnchorManifestDigests: [first?.1, last?.1].compactMap { $0 })
        }
    }

    func verifyStoredMasks() throws {
        var approvedDigests = Set<String>()
        for row in try db.query(Self.maskRevisionRows + "ORDER BY t.source_asset_id,r.id") {
            let bundle = try maskBundle(row)
            if bundle.reviewState == .approved { approvedDigests.insert(try row.text("manifest_sha256")) }
            if bundle.creationMethod == .farnebackV1 && bundle.reviewState != .approved {
                try verifyStoredTrackedMask(row, bundle: bundle)
            }
            guard bundle.creationMethod == .manual else { continue }
            let id = try row.id("clip_instance_id")
            let asset = try asset(id: row.id("source_asset_id"))
            let projectID = try gradeOccurrenceProject(clipID: id, asset: asset)
            let capture = try maskCapture(row)
            guard let sample = bundle.samples.first, let mappingID = UUID(uuidString: capture.mappingVersionID) else {
                throw PersistenceError.corrupt("Invalid saved manual mask identity")
            }
            let source = try maskSourceMetadata(asset, clipID: id, mappingID: mappingID)
            let frame = ManualMaskFrame(clipID: id, mappingID: mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: source.binding.frameIndexDigest, orientation: asset.orientation,
                orientedWidth: asset.width, orientedHeight: asset.height, sampleIndex: sample.sampleIndex, pts: sample.pts)
            _ = try validatedMaskOccurrence(projectID: projectID, frame: frame, requireCurrentMapping: false)
            let range = try validatedMaskSample(frame: frame, asset: asset)
            _ = try readManualMask(row, frame: frame, range: range, capture: capture, bundle: bundle)
        }
        try verifyMaskReviews(approvedDigests: approvedDigests)
    }

    static let maskRevisionRows = """
        SELECT g.id AS region_id,g.clip_instance_id,g.label,r.*,t.source_asset_id,
               s.source_asset_id AS shot_source_id,s.start_ticks AS shot_start_ticks,
               s.end_ticks AS shot_end_ticks,s.timescale AS shot_timescale
        FROM mask_revisions r JOIN mask_tracks t ON t.id=r.mask_track_id JOIN shots s ON s.id=t.shot_id
        LEFT JOIN regions g ON g.mask_track_id=t.id
        """ + " "

    private func maskCapture(_ row: SQLRow) throws -> ManualMaskCapture {
        let captures = try db.query("""
            SELECT child_sha256 FROM blob_edges WHERE parent_sha256=? AND role='manual_mask_capture'
            """, [.text(try row.text("manifest_sha256"))])
        guard captures.count == 1, let capture = captures.first else {
            throw PersistenceError.corrupt("Manual mask is missing its immutable capture")
        }
        let bytes = try artifact(digest: capture.text("child_sha256"))
        let value = try CanonicalJSON.decode(ManualMaskCapture.self, from: bytes)
        guard try CanonicalJSON.encode(value) == bytes else {
            throw PersistenceError.corrupt("Manual mask capture is not canonical")
        }
        return value
    }

    func maskBundle(_ row: SQLRow) throws -> MaskBundle {
        let bytes = try artifact(digest: row.text("manifest_sha256"))
        let bundle = try MaskBundle.decode(bytes)
        guard try bundle.canonicalBytes() == bytes else {
            throw PersistenceError.corrupt("Mask manifest is not canonical")
        }
        return bundle
    }

    private func readManualMask(_ row: SQLRow, frame: ManualMaskFrame, range: RationalRange,
                                capture: ManualMaskCapture, bundle: MaskBundle) throws -> SavedManualMask {
        let digest = try row.text("manifest_sha256")
        let size = try maskSize(frame)
        let orientationDigest = ContentDigest.sha256(try maskOrientationBytes(orientation: frame.orientation,
            width: frame.orientedWidth, height: frame.orientedHeight))
        let binding = MaskSourceBinding(sourceAssetID: frame.sourceAssetID, sourceMediaDigest: frame.sourceMediaDigest,
            frameIndexDigest: frame.frameIndexDigest, orientationTransformDigest: orientationDigest)
        let shot = try maskRange(row, prefix: "shot_")
        guard try row.id("source_asset_id") == frame.sourceAssetID, try row.id("shot_source_id") == frame.sourceAssetID,
              shot.start <= range.start, range.end <= shot.end, try maskRange(row) == range,
              bundle.size == size, bundle.creationMethod == .manual,
              bundle.reviewState == .proposed || bundle.reviewState == .approved,
              bundle.maskTrackID == (try row.id("mask_track_id")), bundle.revisionID == (try row.id("id")),
              bundle.samples.count == 1, let entry = bundle.samples.first, entry.visibility == .visible,
              entry.provenance.kind == .manualAnchor, entry.frameConfidence == 1 else {
            throw PersistenceError.corrupt("Manual mask does not match the saved source frame")
        }
        let mapping = try capture.validatedMapping(frame: frame)
        let captureDigest = ContentDigest.sha256(try CanonicalJSON.encode(capture))
        let config = try jsonArtifact(bundle.adapterConfigDigest).objectValue
        guard config?["capture_sha256"]?.stringValue == captureDigest else {
            throw PersistenceError.corrupt("Manual mask manifest does not bind its authoring context")
        }
        let exact = MaskFrameIdentity(sampleIndex: frame.sampleIndex, pts: frame.pts)
        try bundle.validateCoverage([exact], boundTo: binding, forFinalExport: false)
        let dependencies = try db.query("SELECT role,child_sha256 FROM blob_edges WHERE parent_sha256=?", [.text(digest)])
        let requiredDependencies: [String: String] = [
            "mask_coverage": entry.maskBlobSHA256, "mask_confidence": entry.confidenceBlobSHA256,
            "frame_index": frame.frameIndexDigest, "orientation_transform": orientationDigest,
            "mask_implementation": bundle.workerBuildDigest, "mask_adapter_config": bundle.adapterConfigDigest
        ]
        for (role, child) in requiredDependencies {
            guard try dependencies.contains(where: { try $0.text("role") == role && $0.text("child_sha256") == child }) else {
                throw PersistenceError.corrupt("Missing manual mask artifact dependency")
            }
        }
        let correction: ManualMaskCorrection?
        let regionID = try row.id("region_id")
        if let value = config?["corrected_manifest_sha256"] {
            guard let correctedDigest = value.stringValue, bundle.featherRadiusPx == 0,
                  try dependencies.contains(where: { try $0.text("role") == "corrected_mask_bundle"
                          && $0.text("child_sha256") == correctedDigest }) else { throw MaskBundleError.sourceMismatch }
            let previous = try required(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=? AND r.manifest_sha256=?",
                [.uuid(regionID), .uuid(frame.clipID), .text(correctedDigest)], label: "Tracked correction source")
            let original = try maskBundle(previous)
            guard original.creationMethod == .farnebackV1, original.maskTrackID == bundle.maskTrackID,
                  original.binding == binding, original.samples.contains(where: { $0.frame == exact }) else {
                throw MaskBundleError.sourceMismatch
            }
            correction = ManualMaskCorrection(regionID: regionID, priorManifestDigest: correctedDigest)
        } else {
            correction = nil
        }
        let planes = try bundle.loadPlanes(for: exact, forFinalExport: false, read: artifact)
        guard planes.confidence.littleEndianBytes.allSatisfy({ $0 == 255 }),
              planes.coverage.littleEndianBytes.contains(where: { $0 != 0 }) else {
            throw PersistenceError.corrupt("Manual anchor coverage or confidence plane is invalid")
        }
        return try SavedManualMask(id: regionID, label: row.text("label"), manifestDigest: digest,
                                   reviewState: bundle.reviewState, featherRadius: bundle.featherRadiusPx, sourceRange: range,
                                   previewMapping: mapping, plane: planes.coverage, correction: correction)
    }

    func validateManualMaskReview(_ row: SQLRow, frame: ManualMaskFrame, range: RationalRange, bundle: MaskBundle) throws {
        _ = try readManualMask(row, frame: frame, range: range, capture: maskCapture(row), bundle: bundle)
    }

    func validatedMaskOccurrence(projectID: UUID, frame: ManualMaskFrame,
                                 requireCurrentMapping: Bool = true) throws -> AssetRecord {
        let clip = try required("""
            SELECT c.source_asset_id,c.current_mapping_version_id FROM clip_instances c
            JOIN projects p ON p.id=c.project_id
            WHERE c.id=? AND p.id=? AND (p.deleted_at IS NULL OR ?=0)
            """, [.uuid(frame.clipID), .uuid(projectID), .int(requireCurrentMapping ? 1 : 0)], label: "Mask occurrence")
        guard (!requireCurrentMapping || clip["current_mapping_version_id"].id == frame.mappingID),
              clip["source_asset_id"].id == frame.sourceAssetID else {
            throw PersistenceError.conflict("The source occurrence changed. Select the preview again.")
        }
        let asset = try asset(id: frame.sourceAssetID)
        guard asset.sha256 == frame.sourceMediaDigest,
              (1...8).contains(frame.orientation), asset.orientation == frame.orientation,
              asset.width == frame.orientedWidth, asset.height == frame.orientedHeight else {
            throw PersistenceError.conflict("The source or its orientation changed.")
        }
        if asset.mediaKind == .still {
            let timing = try stillMaskTiming(clipID: frame.clipID, mappingID: frame.mappingID)
            guard frame.frameIndexDigest == timing.digest, frame.sampleIndex == 0, frame.pts == timing.range.start else {
                throw MaskBundleError.sourceMismatch
            }
            return asset
        }
        let mappingDigest = try clipMappingDigest(clipID: frame.clipID, mappingID: frame.mappingID)
        let mapping = try jsonArtifact(mappingDigest).objectValue
        let rate = mapping?["rate"]?.objectValue
        guard asset.frameIndexDigest == frame.frameIndexDigest, mapping?["kind"]?.stringValue == "video",
              mapping?["frame_index_digest"]?.stringValue == frame.frameIndexDigest,
              rate?["numerator"]?.stringValue == "1", rate?["denominator"]?.stringValue == "1" else {
            throw PersistenceError.invalid("Manual masks require a native video occurrence with a declared source mapping.")
        }
        return asset
    }

    private func validatedMaskSample(projectID: UUID, frame: ManualMaskFrame) throws -> RationalRange {
        let asset = try validatedMaskOccurrence(projectID: projectID, frame: frame)
        return try validatedMaskSample(frame: frame, asset: asset)
    }

    private func validatedMaskSample(frame: ManualMaskFrame, asset: AssetRecord) throws -> RationalRange {
        if asset.mediaKind == .still {
            let timing = try stillMaskTiming(clipID: frame.clipID, mappingID: frame.mappingID)
            guard frame.frameIndexDigest == timing.digest, frame.sampleIndex == 0, frame.pts == timing.range.start else {
                throw MaskBundleError.sourceMismatch
            }
            return timing.range
        }
        let dates = try CanonicalJSON.decode(IndexedPresentationTimes.self, from: artifact(digest: frame.frameIndexDigest)).samples
        guard dates.indices.contains(frame.sampleIndex), dates[frame.sampleIndex].pts == frame.pts, let end = asset.sourceRange?.end else {
            throw PersistenceError.conflict("The selected frame does not match its exact presentation timestamp.")
        }
        // Imported indexes are verified to be gap-free. The next PTS is the current sample's exact end.
        let next = frame.sampleIndex + 1
        let range = try RationalRange(start: frame.pts, end: next < dates.count ? dates[next].pts : end)
        let occurrenceRow = try required("""
            SELECT source_start_ticks AS start_ticks,source_end_ticks AS end_ticks,source_timescale AS timescale
            FROM clip_mapping_versions WHERE id=? AND clip_instance_id=?
            """, [.uuid(frame.mappingID), .uuid(frame.clipID)], label: "Manual mask occurrence mapping")
        let occurrence = try maskRange(occurrenceRow)
        guard range.start >= occurrence.start, range.end <= occurrence.end else {
            throw PersistenceError.invalid("The selected frame falls outside the occurrence.")
        }
        return range
    }

    private func manualMaskShot(projectID: UUID, frame: ManualMaskFrame, range: RationalRange) throws -> ShotRecord {
        let shots: [ShotRecord]
        let asset = try asset(id: frame.sourceAssetID)
        if asset.mediaKind == .still {
            let segmentation = try CanonicalJSON.encode([
                "schema_version": "1.0.0", "kind": "still", "source_range": WireValue.encode(range)
            ] as [String: WireValue])
            let digest = ContentDigest.sha256(segmentation)
            shots = try self.shots(assetID: frame.sourceAssetID).filter { $0.segmentationDigest == digest }
        } else if let map = try currentShotMap(projectID: projectID, clipID: frame.clipID) {
            shots = map.shots
        } else {
            func initialDigest(_ range: RationalRange) throws -> String {
                let initial: [String: WireValue] = [
                    "schema_version": "1.0.0", "kind": "initial", "source_range": try WireValue.encode(range),
                    "frame_index_digest": .string(frame.frameIndexDigest)
                ]
                return ContentDigest.sha256(try CanonicalJSON.encode(initial))
            }
            let available = try self.shots(assetID: frame.sourceAssetID)
            let occurrence = try clipSourceRange(clipID: frame.clipID)
            let exactDigest = try initialDigest(occurrence)
            let exact = available.filter { $0.segmentationDigest == exactDigest }
            if exact.isEmpty, let sourceRange = asset.sourceRange {
                let legacyDigest = try initialDigest(sourceRange)
                shots = available.filter { $0.segmentationDigest == legacyDigest }
            } else {
                shots = exact
            }
        }
        guard let shot = shots.first(where: { $0.range.start <= range.start && range.end <= $0.range.end }) else {
            throw PersistenceError.conflict("The selected frame is outside the saved shot map.")
        }
        return shot
    }

    private func maskSize(_ frame: ManualMaskFrame) throws -> MaskRasterSize {
        try MaskRasterSize(orientedSourceWidth: frame.orientedWidth, orientedSourceHeight: frame.orientedHeight)
    }

    func maskRange(_ row: SQLRow, prefix: String = "") throws -> RationalRange {
        let scale = try Int32(row.int(prefix + "timescale"))
        return try RationalRange(start: RationalTime(ticks: row.int(prefix + "start_ticks"), timescale: scale),
                                 end: RationalTime(ticks: row.int(prefix + "end_ticks"), timescale: scale))
    }

    func maskOrientationBytes(orientation: Int, width: Int, height: Int) throws -> Data {
        try CanonicalJSON.encode([
            "schema_version": "1.0.0", "convention": "exif_orientation_top_left_v1",
            "orientation": .int(Int64(orientation)), "oriented_width": .int(Int64(width)),
            "oriented_height": .int(Int64(height))
        ] as [String: WireValue])
    }
}
