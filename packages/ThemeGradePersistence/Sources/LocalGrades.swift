import Foundation
import ThemeGradeContracts
import ThemeGradeMasks

public struct LocalGradeSample: Sendable {
    public let operations: OpsV1
    public let opacity: Double
    public let width: Int
    public let height: Int
    public let coverage: Data
}

/// Immutable recipe and mask identities. Plane bytes are loaded by digest when a frame is requested.
public struct FrozenLocalGrade: Sendable {
    public let dependencyDigests: [String]
    private let recipeDigest: String
    private let sourceAssetID: UUID
    private let clipID: UUID
    private let sourceDigest: String
    private let frameIndexDigest: String
    private let sourceRange: RationalRange?
    private let times: [RationalTime]
    private let layers: [LocalLayerV1]
    private let bindings: [Binding]
    private let store: ContentStore

    fileprivate struct Binding: Sendable {
        let layer: LocalLayerV1
        let bundle: MaskBundle
    }

    fileprivate init(recipeDigest: String, clipID: UUID, source: MaskSourceBinding, sourceRange: RationalRange?,
                     times: [RationalTime], layers: [LocalLayerV1], bindings: [Binding],
                     dependencyDigests: [String], store: ContentStore) {
        self.recipeDigest = recipeDigest
        self.clipID = clipID
        sourceAssetID = source.sourceAssetID
        sourceDigest = source.sourceMediaDigest
        frameIndexDigest = source.frameIndexDigest
        self.sourceRange = sourceRange
        self.times = times
        self.layers = layers
        self.bindings = bindings
        self.dependencyDigests = dependencyDigests
        self.store = store
    }

    public func validatePreview(recipe: RecipeV1, sourceDigest: String, frameIndexDigest: String) throws {
        guard sourceRange == nil, clipID == recipe.clipInstanceID, sourceAssetID == recipe.sourceAssetID,
              layers == recipe.localLayers,
              self.sourceDigest == sourceDigest, self.frameIndexDigest == frameIndexDigest else {
            throw MaskBundleError.sourceMismatch
        }
    }

    public func validateExport(recipe: RecipeV1, sourceDigest: String, frameIndexDigest: String,
                               sourceRange: RationalRange) throws {
        guard self.sourceRange == sourceRange, self.sourceDigest == sourceDigest,
              self.frameIndexDigest == frameIndexDigest,
              ContentDigest.sha256(try CanonicalJSON.encode(recipe)) == recipeDigest else {
            throw MaskBundleError.sourceMismatch
        }
    }

    public func samples(at time: RationalTime, sampleIndex: Int) throws -> [LocalGradeSample] {
        guard times.indices.contains(sampleIndex), times[sampleIndex] == time,
              sourceRange.map({ $0.start <= time && time < $0.end }) ?? true else {
            throw MaskBundleError.missingSample(sampleIndex)
        }
        let identity = MaskFrameIdentity(sampleIndex: sampleIndex, pts: time)
        var resolved: [LocalGradeSample] = []
        for binding in bindings {
            guard let ops = binding.layer.operations(at: time) else { continue }
            let bundle = binding.bundle
            let sample = try bundle.sample(for: identity, forFinalExport: sourceRange != nil)
            guard sample.visibility != .unknown else { throw MaskBundleError.reviewRequired }
            let count = bundle.size.width * bundle.size.height * 2
            let bytes = try store.get(sample.maskBlobSHA256, maxBytes: Int64(count))
            guard bytes.count == count else { throw MaskBundleError.planeDigestMismatch }
            resolved.append(LocalGradeSample(operations: ops, opacity: binding.layer.opacity,
                width: bundle.size.width, height: bundle.size.height, coverage: bytes))
        }
        return resolved
    }
}

extension ProjectCoordinator {
    public func previewLocalGrade(gradeID: UUID) throws -> FrozenLocalGrade {
        try localGradePlan(gradeID: gradeID, sourceRange: nil)
    }

    public func freezeLocalGrade(gradeID: UUID, sourceRange: RationalRange) throws -> FrozenLocalGrade {
        try localGradePlan(gradeID: gradeID, sourceRange: sourceRange)
    }

    private func localGradePlan(gradeID: UUID, sourceRange: RationalRange?) throws -> FrozenLocalGrade {
        try locked {
            let grade = try grade(id: gradeID)
            let recipe = try recipe(gradeID: gradeID)
            let occurrence = try clip(id: grade.clipID)
            let asset = try asset(id: grade.sourceAssetID)
            guard let source = asset.sourceRange, let index = asset.frameIndexDigest, occurrence.sourceAssetID == asset.id else {
                throw MaskBundleError.sourceMismatch
            }
            let binding = try localMaskSource(asset, index: index)
            let times = try Self.verifyFrameIndex(artifact(digest: index), sourceRange: source)
            func firstIndex(atOrAfter time: RationalTime) -> Int {
                var lower = 0
                var upper = times.count
                while lower < upper {
                    let middle = lower + (upper - lower) / 2
                    if times[middle] < time { lower = middle + 1 }
                    else { upper = middle }
                }
                return lower
            }

            if let sourceRange {
                let first = firstIndex(atOrAfter: sourceRange.start)
                let end = firstIndex(atOrAfter: sourceRange.end)
                guard first < end, times[first] == sourceRange.start,
                      (end == times.count ? source.end : times[end]) == sourceRange.end else {
                    throw MaskBundleError.invalidReview
                }
            }
            var dependencies = Set<String>()
            var bindings: [FrozenLocalGrade.Binding] = []
            for layer in recipe.localLayers {
                let (row, stored) = try localMask(layer, clipID: grade.clipID, asset: asset, binding: binding)
                let bundle: MaskBundle
                if let sourceRange {
                    let first = firstIndex(atOrAfter: max(layer.sourceRange.start, sourceRange.start))
                    let after = firstIndex(atOrAfter: min(layer.sourceRange.end, sourceRange.end))
                    guard first < after else { continue }
                    let exact = try RationalRange(start: times[first], end: after == times.count ? source.end : times[after])
                    bundle = try authenticateMaskForFinalExport(projectID: occurrence.projectID, clipID: grade.clipID,
                        mappingID: grade.mappingID, regionID: row.id("region_id"), manifestDigest: layer.maskRevisionDigest,
                        sourceBinding: binding, sourceRange: exact)
                    let frames = (first..<after).map { MaskFrameIdentity(sampleIndex: $0, pts: times[$0]) }
                    try bundle.validateCoverage(frames, boundTo: binding, forFinalExport: true)
                    guard let review = bundle.samples.first?.provenance.reviewEventID else {
                        throw MaskBundleError.reviewRequired
                    }
                    let event = try required("SELECT payload_sha256 FROM project_events WHERE id=?",
                                             [.uuid(review)], label: "Mask review event")
                    dependencies.insert(try event.text("payload_sha256"))
                } else {
                    bundle = stored
                }
                dependencies.insert(layer.maskRevisionDigest)
                bindings.append(.init(layer: layer, bundle: bundle))
            }
            return FrozenLocalGrade(recipeDigest: grade.recipeDigest, clipID: grade.clipID, source: binding, sourceRange: sourceRange,
                times: times, layers: recipe.localLayers, bindings: bindings, dependencyDigests: dependencies.sorted(),
                store: store)
        }
    }

    func validateLocalMaskBindings(_ recipe: RecipeV1, asset: AssetRecord) throws {
        guard !recipe.localLayers.isEmpty else { return }
        guard let index = asset.frameIndexDigest else { throw MaskBundleError.sourceMismatch }
        let binding = try localMaskSource(asset, index: index)
        for layer in recipe.localLayers {
            _ = try localMask(layer, clipID: recipe.clipInstanceID, asset: asset, binding: binding)
        }
    }

    private func localMaskSource(_ asset: AssetRecord, index: String) throws -> MaskSourceBinding {
        let orientation = try maskOrientationBytes(orientation: asset.orientation, width: asset.width, height: asset.height)
        return MaskSourceBinding(sourceAssetID: asset.id, sourceMediaDigest: asset.sha256, frameIndexDigest: index,
                                 orientationTransformDigest: ContentDigest.sha256(orientation))
    }

    private func localMask(_ layer: LocalLayerV1, clipID: UUID, asset: AssetRecord,
                           binding: MaskSourceBinding) throws -> (SQLRow, MaskBundle) {
        let rows = try db.query(Self.maskRevisionRows + "WHERE g.clip_instance_id=? AND r.mask_track_id=? AND r.manifest_sha256=?",
                                [.uuid(clipID), .uuid(layer.maskTrackID), .text(layer.maskRevisionDigest)])
        guard rows.count == 1, let row = rows.first, let source = asset.sourceRange,
              source.start <= layer.sourceRange.start, layer.sourceRange.end <= source.end else {
            throw MaskBundleError.sourceMismatch
        }
        let bundle = try maskBundle(row)
        guard try row.id("source_asset_id") == asset.id, try row.id("shot_source_id") == asset.id,
              bundle.binding == binding, bundle.maskTrackID == layer.maskTrackID, bundle.revisionID == (try row.id("id")) else {
            throw MaskBundleError.sourceMismatch
        }
        guard bundle.reviewState != .rejected else { throw MaskBundleError.reviewRequired }
        return (row, bundle)
    }
}
