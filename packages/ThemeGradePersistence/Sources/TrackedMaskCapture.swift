import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePlanning

public struct MaskTrackingExpectation: Sendable {
    public let binding: MaskSourceBinding
    public let trackID: UUID
    public let revisionID: UUID
    public let size: MaskRasterSize
    public let inputProfile: ColorProfile
    public let featherRadiusPx: Double
    public let frames: [MaskFrameIdentity]

    public init(binding: MaskSourceBinding, trackID: UUID, revisionID: UUID, size: MaskRasterSize,
                featherRadiusPx: Double, frames: [MaskFrameIdentity], inputProfile: ColorProfile = .rec709) {
        self.binding = binding
        self.trackID = trackID
        self.revisionID = revisionID
        self.size = size
        self.inputProfile = inputProfile
        self.featherRadiusPx = featherRadiusPx
        self.frames = frames
    }
}

public struct CapturedTrackedMask: Sendable {
    public let bundle: MaskBundle
    public let manifest: Data
    public let trackerConfig: Data
    public let reviewSpans: [JSONValue]
}

public struct TrackedMaskReviewSpan: Equatable, Sendable, Identifiable {
    public let frames: Range<Int>
    public let sourceRange: RationalRange
    public let reasons: [String]
    public let lastReliableSampleIndices: [Int]

    public var id: Int { frames.lowerBound }
}

extension ProjectCoordinator {
    /// Streams verified planes to native staging. Publish a revision only after the whole call succeeds.
    public func captureTrackedMaskChunk(worker: WorkerClient, scope: WorkerScope, payload: JSONValue,
                                        inputs: [WorkerInput], expectation: MaskTrackingExpectation,
                                        receivePlane: (String, Data) throws -> Void) throws -> CapturedTrackedMask {
        let frames = expectation.frames
        guard let range = scope.sourceRange, let first = frames.first, let last = frames.last,
              let proxyFrames = payload["frames"]?.arrayValue, proxyFrames.count == frames.count,
              proxyFrames.allSatisfy({ $0["image"]?["profile_id"] == .string(expectation.inputProfile.rawValue) }),
              frames.count <= 7_200, first.pts == range.start, last.pts < range.end,
              frames.allSatisfy({ (0..<108_000).contains($0.sampleIndex) }),
              zip(frames, frames.dropFirst()).allSatisfy({ $0.sampleIndex + 1 == $1.sampleIndex && $0.pts < $1.pts }),
              scope.sourceAssetID == expectation.binding.sourceAssetID,
              scope.sourceDigest == expectation.binding.sourceMediaDigest else {
            throw PersistenceError.invalid("Tracking must use the frozen input profile and contiguous source range.")
        }
        return try worker.runMaskTracking(scope: scope, payload: payload, inputs: inputs) { response, attempt in
            try verifyTrackedMaskResult(response, at: attempt, expectation: expectation, range: range,
                                        receivePlane: receivePlane)
        }
    }

    private func verifyTrackedMaskResult(_ response: JSONValue, at attempt: URL, expectation: MaskTrackingExpectation,
                                         range: RationalRange, receivePlane: (String, Data) throws -> Void) throws -> CapturedTrackedMask {
        let outputDirectory = "outputs/mask-track"
        let manifestPath = outputDirectory + "/manifest.json"
        guard case let .object(fields) = response,
              Set(fields.keys) == ["schema_version", "manifest", "planes_directory", "review_spans", "tracker"],
              response["schema_version"] == .string("1.0.0"),
              response["planes_directory"] == .string(outputDirectory),
              let ref = response["manifest"], case let .object(artifact) = ref,
              Set(artifact.keys) == ["relative_path", "media_type", "role", "sha256", "byte_length"],
              ref["relative_path"] == .string(manifestPath), ref["media_type"] == .string("application/json"),
              ref["role"] == .string("manifest"), let digest = ref["sha256"]?.stringValue,
              let lengthText = ref["byte_length"]?.stringValue, let length = Int64(lengthText),
              (1...8 * 1024 * 1024).contains(length), String(length) == lengthText,
              let reviewSpans = response["review_spans"]?.arrayValue, let tracker = response["tracker"] else {
            throw PersistenceError.invalid("Tracking output has an invalid staged artifact reference.")
        }
        let manifest = try verifyJobArtifact(root: attempt, relativePath: manifestPath, sha256: digest, byteLength: length)
        let bundle = try MaskBundle.decode(manifest)
        let configuration = try CanonicalJSON.encode(tracker)
        guard bundle.binding == expectation.binding, bundle.maskTrackID == expectation.trackID,
              bundle.revisionID == expectation.revisionID, bundle.size == expectation.size,
              bundle.featherRadiusPx == expectation.featherRadiusPx,
              bundle.samples.map(\.frame) == expectation.frames, bundle.creationMethod == .farnebackV1,
              bundle.reviewState == (reviewSpans.isEmpty ? .proposed : .needsReview),
              tracker["adapter_id"] == .string(bundle.creationMethod.rawValue),
              tracker["adapter_version"] == .string(bundle.creationVersion),
              tracker["threads"] == .number(1), tracker["opencl"] == .bool(false),
              ContentDigest.sha256(configuration) == bundle.adapterConfigDigest,
              try bundle.canonicalBytes() == manifest else {
            throw PersistenceError.corrupt("Tracking output does not match the frozen source, frames or tracker.")
        }
        _ = try trackingReviewSpans(reviewSpans, frames: expectation.frames, range: range)

        let planeBytes = Int64(bundle.size.width * bundle.size.height * 2)
        for planeDigest in bundle.dependencyDigests {
            try Task.checkCancellation()
            let path = outputDirectory + "/" + planeDigest + ".u16le"
            let bytes = try verifyJobArtifact(root: attempt, relativePath: path, sha256: planeDigest, byteLength: planeBytes)
            try receivePlane(planeDigest, bytes)
        }
        try Task.checkCancellation()
        return CapturedTrackedMask(bundle: bundle, manifest: manifest, trackerConfig: configuration, reviewSpans: reviewSpans)
    }

    func trackingReviewSpans(_ spans: [JSONValue], frames: [MaskFrameIdentity], range: RationalRange) throws
        -> [TrackedMaskReviewSpan] {
        guard let first = frames.first, let last = frames.last, spans.count <= frames.count else {
            throw PersistenceError.invalid("Tracking diagnostics do not match the frozen frames.")
        }
        func index(_ value: JSONValue?) -> Int? {
            guard case let .number(number)? = value, let index = Int(exactly: number),
                  (first.sampleIndex...last.sampleIndex).contains(index) else { return nil }
            return index
        }

        var previous = first.sampleIndex - 1
        var verified: [TrackedMaskReviewSpan] = []
        for span in spans {
            guard case let .object(fields) = span,
                  Set(fields.keys) == ["first_sample_index", "last_sample_index", "source_range",
                                       "reasons", "last_reliable_sample_indices"],
                  let start = index(span["first_sample_index"]), let end = index(span["last_sample_index"]),
                  previous < start, start <= end, let declared = span["source_range"],
                  let reasons = span["reasons"]?.arrayValue, !reasons.isEmpty,
                  reasons.allSatisfy({ $0.stringValue.map { !$0.isEmpty && $0.utf8.count <= 64 } ?? false }),
                  let reliable = span["last_reliable_sample_indices"]?.arrayValue,
                  reliable.allSatisfy({ index($0) != nil }) else {
                throw PersistenceError.corrupt("Tracking diagnostics contain an invalid review interval.")
            }
            let actual = try CanonicalJSON.decode(RationalRange.self, from: CanonicalJSON.encode(declared))
            let startTime = frames[start - first.sampleIndex].pts
            let endTime = end == last.sampleIndex ? range.end : frames[end - first.sampleIndex + 1].pts
            guard actual.start == startTime, actual.end == endTime else {
                throw PersistenceError.corrupt("Tracking diagnostics do not match exact source time.")
            }
            previous = end
            verified.append(TrackedMaskReviewSpan(frames: start..<(end + 1), sourceRange: actual,
                reasons: reasons.compactMap(\.stringValue), lastReliableSampleIndices: reliable.compactMap { index($0) }))
        }
        return verified
    }
}
