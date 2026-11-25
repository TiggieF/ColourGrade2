import Foundation
import ThemeGradeContracts

public struct MaskSourceBinding: Equatable, Sendable {
    public let sourceAssetID: UUID
    public let sourceMediaDigest: String
    public let frameIndexDigest: String
    public let orientationTransformDigest: String

    public init(sourceAssetID: UUID, sourceMediaDigest: String, frameIndexDigest: String, orientationTransformDigest: String) {
        self.sourceAssetID = sourceAssetID
        self.sourceMediaDigest = sourceMediaDigest
        self.frameIndexDigest = frameIndexDigest
        self.orientationTransformDigest = orientationTransformDigest
    }
}

public struct MaskFrameIdentity: Equatable, Sendable {
    public let sampleIndex: Int
    public let pts: RationalTime

    public init(sampleIndex: Int, pts: RationalTime) {
        self.sampleIndex = sampleIndex
        self.pts = pts
    }
}

public enum MaskVisibility: String, Codable, Sendable {
    case visible, invisible, unknown
}

public struct MaskAnchorProvenance: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case manualAnchor = "manual_anchor"
        case propagated
        case explicitInvisible = "explicit_invisible"
    }
    public enum Direction: String, Codable, Sendable {
        case none, forward, backward
    }

    public let kind: Kind
    public let anchorSampleIndices: [Int]
    public let direction: Direction
    public let reviewEventID: UUID?

    public init(kind: Kind, anchorSampleIndices: [Int], direction: Direction, reviewEventID: UUID?) {
        self.kind = kind
        self.anchorSampleIndices = anchorSampleIndices
        self.direction = direction
        self.reviewEventID = reviewEventID
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind, direction
        case anchorSampleIndices = "anchor_sample_indices"
        case reviewEventID = "review_event_id"
    }

    public init(from decoder: Decoder) throws {
        let fields = try maskFields(decoder, keys: CodingKeys.self)
        self.init(kind: try fields.decode(Kind.self, forKey: .kind),
            anchorSampleIndices: try fields.decode([Int].self, forKey: .anchorSampleIndices),
            direction: try fields.decode(Direction.self, forKey: .direction),
            reviewEventID: try fields.decodeIfPresent(String.self, forKey: .reviewEventID).map(UUIDv7.parse))
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(kind, forKey: .kind)
        try fields.encode(anchorSampleIndices, forKey: .anchorSampleIndices)
        try fields.encode(direction, forKey: .direction)
        try fields.encode(reviewEventID?.uuidString.lowercased(), forKey: .reviewEventID)
    }
}

public struct MaskBundleSample: Codable, Equatable, Sendable {
    public let sampleIndex: Int
    public let pts: RationalTime
    public let maskBlobSHA256: String
    public let confidenceBlobSHA256: String
    public let frameConfidence: Double
    public let visibility: MaskVisibility
    public let provenance: MaskAnchorProvenance

    public var frame: MaskFrameIdentity { MaskFrameIdentity(sampleIndex: sampleIndex, pts: pts) }

    public init(sampleIndex: Int, pts: RationalTime, maskBlobSHA256: String, confidenceBlobSHA256: String,
                frameConfidence: Double, visibility: MaskVisibility, provenance: MaskAnchorProvenance) {
        self.sampleIndex = sampleIndex
        self.pts = pts
        self.maskBlobSHA256 = maskBlobSHA256
        self.confidenceBlobSHA256 = confidenceBlobSHA256
        self.frameConfidence = frameConfidence
        self.visibility = visibility
        self.provenance = provenance
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case sampleIndex = "sample_index"
        case pts
        case maskBlobSHA256 = "mask_blob_sha256"
        case confidenceBlobSHA256 = "confidence_blob_sha256"
        case frameConfidence = "frame_confidence"
        case visibility = "visibility_state"
        case provenance = "anchor_provenance"
    }

    public init(from decoder: Decoder) throws {
        let fields = try maskFields(decoder, keys: CodingKeys.self)
        self.init(sampleIndex: try fields.decode(Int.self, forKey: .sampleIndex),
            pts: try fields.decode(RationalTime.self, forKey: .pts),
            maskBlobSHA256: try fields.decode(String.self, forKey: .maskBlobSHA256),
            confidenceBlobSHA256: try fields.decode(String.self, forKey: .confidenceBlobSHA256),
            frameConfidence: try fields.decode(Double.self, forKey: .frameConfidence),
            visibility: try fields.decode(MaskVisibility.self, forKey: .visibility),
            provenance: try fields.decode(MaskAnchorProvenance.self, forKey: .provenance))
    }

    fileprivate func reviewed(event: UUID) -> Self {
        Self(sampleIndex: sampleIndex, pts: pts, maskBlobSHA256: maskBlobSHA256,
             confidenceBlobSHA256: confidenceBlobSHA256, frameConfidence: frameConfidence, visibility: visibility,
             provenance: MaskAnchorProvenance(kind: provenance.kind, anchorSampleIndices: provenance.anchorSampleIndices,
                                              direction: provenance.direction, reviewEventID: event))
    }
}

public enum MaskBundleError: LocalizedError, Equatable {
    case sourceMismatch
    case missingSample(Int)
    case reviewRequired
    case invalidReview
    case planeDigestMismatch
    case resourceLimit

    public var errorDescription: String? {
        switch self {
        case .sourceMismatch: "The mask belongs to a different source, frame index or orientation."
        case let .missingSample(index): "The mask does not cover source sample \(index)."
        case .reviewRequired: "Review the exact mask revision before final export."
        case .invalidReview: "The requested interval or mask state cannot be approved."
        case .planeDigestMismatch: "A saved mask plane did not match its manifest."
        case .resourceLimit: "The mask manifest exceeds the supported resource limit."
        }
    }
}

public struct MaskBundle: Codable, Equatable, Sendable {
    public enum CreationMethod: String, Codable, Sendable {
        case manual
        case farnebackV1 = "farneback_v1"
        case sam2Adapter = "sam2_adapter"
    }
    public enum ReviewState: String, Codable, Sendable {
        case proposed, approved, rejected
        case needsReview = "needs_review"
    }

    private static let maximumSamples = 108_000
    private static let maximumWireBytes = 64 * 1024 * 1024

    public let binding: MaskSourceBinding
    public let maskTrackID: UUID
    public let revisionID: UUID
    public let size: MaskRasterSize
    public let creationMethod: CreationMethod
    public let creationVersion: String
    public let featherRadiusPx: Double
    public let workerBuildDigest: String
    public let adapterConfigDigest: String
    public let modelWeightsDigest: String?
    public let reviewState: ReviewState
    public let samples: [MaskBundleSample]

    public init(binding: MaskSourceBinding, maskTrackID: UUID, revisionID: UUID, size: MaskRasterSize,
                creationMethod: CreationMethod, creationVersion: String, featherRadiusPx: Double,
                workerBuildDigest: String, adapterConfigDigest: String, modelWeightsDigest: String? = nil,
                reviewState: ReviewState, samples: [MaskBundleSample]) throws {
        self.binding = binding
        self.maskTrackID = maskTrackID
        self.revisionID = revisionID
        self.size = size
        self.creationMethod = creationMethod
        self.creationVersion = creationVersion
        self.featherRadiusPx = featherRadiusPx
        self.workerBuildDigest = workerBuildDigest
        self.adapterConfigDigest = adapterConfigDigest
        self.modelWeightsDigest = modelWeightsDigest
        self.reviewState = reviewState
        self.samples = samples
        try validate()
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion = "schema_version"
        case sourceAssetID = "source_asset_id"
        case sourceMediaDigest = "source_media_digest"
        case frameIndexDigest = "frame_index_digest"
        case orientationTransformDigest = "orientation_transform_digest"
        case maskTrackID = "mask_track_id"
        case revisionID = "revision_id"
        case width, height
        case creationMethod = "creation_method"
        case creationVersion = "creation_version"
        case featherRadiusPx = "feather_radius_px"
        case workerBuildDigest = "worker_build_digest"
        case adapterConfigDigest = "adapter_config_digest"
        case modelWeightsDigest = "model_weights_digest"
        case reviewState = "review_state"
        case samples
    }

    public init(from decoder: Decoder) throws {
        let fields = try maskFields(decoder, keys: CodingKeys.self)
        guard try fields.decode(String.self, forKey: .schemaVersion) == "1.0.0" else {
            throw ContractError.unsupported("Unsupported mask manifest version.")
        }
        let binding = try MaskSourceBinding(
            sourceAssetID: UUIDv7.parse(fields.decode(String.self, forKey: .sourceAssetID)),
            sourceMediaDigest: fields.decode(String.self, forKey: .sourceMediaDigest),
            frameIndexDigest: fields.decode(String.self, forKey: .frameIndexDigest),
            orientationTransformDigest: fields.decode(String.self, forKey: .orientationTransformDigest))
        try self.init(binding: binding,
            maskTrackID: UUIDv7.parse(fields.decode(String.self, forKey: .maskTrackID)),
            revisionID: UUIDv7.parse(fields.decode(String.self, forKey: .revisionID)),
            size: MaskRasterSize(width: fields.decode(Int.self, forKey: .width), height: fields.decode(Int.self, forKey: .height)),
            creationMethod: fields.decode(CreationMethod.self, forKey: .creationMethod),
            creationVersion: fields.decode(String.self, forKey: .creationVersion),
            featherRadiusPx: fields.decode(Double.self, forKey: .featherRadiusPx),
            workerBuildDigest: fields.decode(String.self, forKey: .workerBuildDigest),
            adapterConfigDigest: fields.decode(String.self, forKey: .adapterConfigDigest),
            modelWeightsDigest: fields.decodeIfPresent(String.self, forKey: .modelWeightsDigest),
            reviewState: fields.decode(ReviewState.self, forKey: .reviewState),
            samples: fields.decode([MaskBundleSample].self, forKey: .samples))
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode("1.0.0", forKey: .schemaVersion)
        try fields.encode(binding.sourceAssetID.uuidString.lowercased(), forKey: .sourceAssetID)
        try fields.encode(binding.sourceMediaDigest, forKey: .sourceMediaDigest)
        try fields.encode(binding.frameIndexDigest, forKey: .frameIndexDigest)
        try fields.encode(binding.orientationTransformDigest, forKey: .orientationTransformDigest)
        try fields.encode(maskTrackID.uuidString.lowercased(), forKey: .maskTrackID)
        try fields.encode(revisionID.uuidString.lowercased(), forKey: .revisionID)
        try fields.encode(size.width, forKey: .width)
        try fields.encode(size.height, forKey: .height)
        try fields.encode(creationMethod, forKey: .creationMethod)
        try fields.encode(creationVersion, forKey: .creationVersion)
        try fields.encode(featherRadiusPx, forKey: .featherRadiusPx)
        try fields.encode(workerBuildDigest, forKey: .workerBuildDigest)
        try fields.encode(adapterConfigDigest, forKey: .adapterConfigDigest)
        try fields.encode(modelWeightsDigest, forKey: .modelWeightsDigest)
        try fields.encode(reviewState, forKey: .reviewState)
        try fields.encode(samples, forKey: .samples)
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumWireBytes else { throw MaskBundleError.resourceLimit }
        return try CanonicalJSON.decode(Self.self, from: data)
    }

    public func canonicalBytes() throws -> Data {
        let data = try CanonicalJSON.encode(self)
        guard data.count <= Self.maximumWireBytes else { throw MaskBundleError.resourceLimit }
        return data
    }

    public func digest() throws -> String {
        try ContentDigest.sha256(canonicalBytes())
    }

    public var dependencyDigests: [String] {
        var digests = Set<String>()
        for sample in samples {
            digests.insert(sample.maskBlobSHA256)
            digests.insert(sample.confidenceBlobSHA256)
        }
        return digests.sorted()
    }

    /// Checks manifest coverage. The coordinator must authenticate the referenced review events.
    public func validateCoverage(_ exactFrames: [MaskFrameIdentity], boundTo expectedBinding: MaskSourceBinding,
                                 forFinalExport: Bool) throws {
        guard binding == expectedBinding else { throw MaskBundleError.sourceMismatch }
        guard !exactFrames.isEmpty else { throw MaskBundleError.invalidReview }
        for frame in exactFrames {
            _ = try sample(for: frame, forFinalExport: forFinalExport)
        }
    }

    /// The caller binds the new digest and the reserved ProjectEvent in the same durable transaction.
    public func approving(_ exactFrames: [MaskFrameIdentity], revisionID: UUID, reviewEventID: UUID,
                          markInvisible: Bool = false) throws -> Self {
        guard reviewState == .proposed || reviewState == .needsReview, revisionID != self.revisionID,
              UUIDv7.isValid(reviewEventID), let first = exactFrames.first, let last = exactFrames.last,
              !markInvisible || creationMethod == .farnebackV1 else { throw MaskBundleError.invalidReview }
        let intervalAnchors = first == last ? [first.sampleIndex] : [first.sampleIndex, last.sampleIndex]
        let zeroDigest = markInvisible ? ContentDigest.sha256(Data(count: size.count * 2)) : nil
        let reviewed = try exactFrames.map { frame in
            let sample = try sample(for: frame, forFinalExport: false)
            if let zeroDigest {
                return MaskBundleSample(sampleIndex: sample.sampleIndex, pts: sample.pts,
                    maskBlobSHA256: zeroDigest, confidenceBlobSHA256: sample.confidenceBlobSHA256,
                    frameConfidence: sample.frameConfidence, visibility: .invisible,
                    provenance: MaskAnchorProvenance(kind: .explicitInvisible, anchorSampleIndices: intervalAnchors,
                                                     direction: .none, reviewEventID: reviewEventID))
            }
            guard sample.visibility != .unknown else { throw MaskBundleError.invalidReview }
            return sample.reviewed(event: reviewEventID)
        }
        return try Self(binding: binding, maskTrackID: maskTrackID, revisionID: revisionID, size: size,
            creationMethod: creationMethod, creationVersion: creationVersion, featherRadiusPx: featherRadiusPx,
            workerBuildDigest: workerBuildDigest, adapterConfigDigest: adapterConfigDigest,
            modelWeightsDigest: modelWeightsDigest, reviewState: .approved, samples: reviewed)
    }

    public func loadPlanes(for frame: MaskFrameIdentity, forFinalExport: Bool, read: (String) throws -> Data)
        throws -> (coverage: MaskPlane, confidence: MaskPlane) {
        let sample = try sample(for: frame, forFinalExport: forFinalExport)
        func verifiedPlane(_ digest: String) throws -> MaskPlane {
            let bytes = try read(digest)
            guard bytes.count == size.count * 2, ContentDigest.sha256(bytes) == digest else {
                throw MaskBundleError.planeDigestMismatch
            }
            return try MaskPlane(size: size, littleEndianBytes: bytes)
        }
        let coverage = try verifiedPlane(sample.maskBlobSHA256)
        let confidence = sample.confidenceBlobSHA256 == sample.maskBlobSHA256
            ? coverage : try verifiedPlane(sample.confidenceBlobSHA256)
        return (coverage, confidence)
    }

    private func sample(for frame: MaskFrameIdentity, forFinalExport: Bool) throws -> MaskBundleSample {
        if forFinalExport && reviewState != .approved { throw MaskBundleError.reviewRequired }
        var lower = 0
        var upper = samples.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if samples[middle].sampleIndex < frame.sampleIndex { lower = middle + 1 }
            else { upper = middle }
        }
        guard lower < samples.count, samples[lower].frame == frame else {
            throw MaskBundleError.missingSample(frame.sampleIndex)
        }
        return samples[lower]
    }

    private func validate() throws {
        guard samples.count <= Self.maximumSamples else { throw MaskBundleError.resourceLimit }
        let identities = [binding.sourceAssetID, maskTrackID, revisionID]
        let hashes = [binding.sourceMediaDigest, binding.frameIndexDigest, binding.orientationTransformDigest,
                      workerBuildDigest, adapterConfigDigest]
        guard identities.allSatisfy(UUIDv7.isValid), hashes.allSatisfy(ContentDigest.isValid),
              !creationVersion.isEmpty, creationVersion.unicodeScalars.count <= 128, (0...32).contains(featherRadiusPx),
              !samples.isEmpty else { throw ContractError.invalid("Invalid mask manifest header.") }
        if creationMethod == .sam2Adapter {
            guard let modelWeightsDigest, ContentDigest.isValid(modelWeightsDigest) else {
                throw ContractError.invalid("A model-tracked mask must bind its model weights.")
            }
        } else if modelWeightsDigest != nil {
            throw ContractError.invalid("This mask method does not use model weights.")
        }

        let zeroPlane = samples.contains { $0.visibility == .invisible }
            ? ContentDigest.sha256(Data(count: size.count * 2)) : nil
        var previous: MaskBundleSample?
        for sample in samples {
            let provenance = sample.provenance
            let anchors = provenance.anchorSampleIndices
            guard (0..<Self.maximumSamples).contains(sample.sampleIndex),
                  ContentDigest.isValid(sample.maskBlobSHA256), ContentDigest.isValid(sample.confidenceBlobSHA256),
                  (0...1).contains(sample.frameConfidence), !anchors.isEmpty,
                  anchors.allSatisfy({ (0..<Self.maximumSamples).contains($0) }),
                  zip(anchors, anchors.dropFirst()).allSatisfy({ $0 < $1 }),
                  provenance.reviewEventID.map(UUIDv7.isValid) ?? true else {
                throw ContractError.invalid("Invalid mask sample or anchor provenance.")
            }
            if reviewState == .approved && (sample.visibility == .unknown || provenance.reviewEventID == nil) {
                throw MaskBundleError.invalidReview
            }
            if let previous {
                guard previous.sampleIndex < sample.sampleIndex, previous.pts < sample.pts else {
                    throw ContractError.invalid("Mask samples must be in exact source order.")
                }
                if reviewState == .approved && sample.sampleIndex - previous.sampleIndex != 1 {
                    throw MaskBundleError.invalidReview
                }
            }
            previous = sample
            switch provenance.kind {
            case .manualAnchor:
                guard provenance.direction == .none, anchors == [sample.sampleIndex], sample.visibility == .visible else {
                    throw ContractError.invalid("A manual mask must identify its own visible source sample.")
                }
            case .propagated:
                let forward = provenance.direction == .forward && anchors.allSatisfy { $0 < sample.sampleIndex }
                let backward = provenance.direction == .backward && anchors.allSatisfy { $0 > sample.sampleIndex }
                guard creationMethod != .manual, sample.visibility != .invisible, forward || backward else {
                    throw ContractError.invalid("A tracked mask must identify an anchor in its propagation direction.")
                }
            case .explicitInvisible:
                guard provenance.direction == .none, sample.visibility == .invisible,
                      sample.maskBlobSHA256 == zeroPlane else {
                    throw ContractError.invalid("An invisible sample must use a zero-coverage plane.")
                }
            }
        }
    }
}

private struct MaskWireKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

private func maskFields<Key: CodingKey & CaseIterable>(_ decoder: Decoder, keys: Key.Type)
    throws -> KeyedDecodingContainer<Key> {
    let observed = try decoder.container(keyedBy: MaskWireKey.self).allKeys.map(\.stringValue)
    guard Set(observed) == Set(keys.allCases.map(\.stringValue)) else {
        throw ContractError.invalid("Mask manifest fields do not match the supported schema.")
    }
    return try decoder.container(keyedBy: keys)
}
