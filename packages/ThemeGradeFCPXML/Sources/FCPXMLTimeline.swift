import Foundation
import ThemeGradeContracts
import ThemeGradeMedia

public struct FCPXMLTimeline: Sendable {
    public let document: FCPXMLDocument
    public let originalXMLSHA256: String
    public let duration: RationalTime
    public let spine: [FCPXMLMappedItem]
    public let pictureSources: [String: FCPXMLPictureEvidence]

    /// Connected audio is retained for editor interchange. Native preview uses the picture asset's programme.
    public var hasConnectedAudio: Bool { spine.contains { !$0.connectedAudio.isEmpty } }
}

public struct FCPXMLMappedItem: Sendable {
    public let item: FCPXMLTimelineItem
    /// Half-open interval in sequence time, measured from its timecode origin.
    public let timelineRange: RationalRange
    public let picture: FCPXMLPictureClip?
    public let connectedAudio: [FCPXMLConnectedAudio]
}

public struct FCPXMLPictureClip: Sendable {
    public let clipInstanceID: UUID
    public let assetID: String
    public let xmlSourceRange: RationalRange
    public let sourceRange: RationalRange
    /// Half-open indices into the asset's verified presentation frame index.
    public let sourceFrames: Range<Int>
}

public struct FCPXMLConnectedAudio: Sendable {
    public let item: FCPXMLTimelineItem
    public let asset: FCPXMLAsset
    public let timelineRange: RationalRange
    public let xmlSourceRange: RationalRange
}

public struct FCPXMLSourceTimecode: Codable, Equatable, Sendable {
    /// Timecode coordinates at the first and last picture PTS, expressed as elapsed frame time.
    public let first: RationalTime
    public let last: RationalTime
    public let dropFrame: Bool

    public init(first: RationalTime, last: RationalTime, dropFrame: Bool) {
        self.first = first
        self.last = last
        self.dropFrame = dropFrame
    }
}

/// Trusted local probe evidence. The decoded PTS values are separate from the presentation index.
public struct FCPXMLPictureEvidence: Sendable {
    public let sourceSHA256: String
    public let width: Int
    public let height: Int
    public let frameIndex: VideoFrameIndex
    public let decodedFirstPTS: RationalTime
    public let decodedLastPTS: RationalTime
    public let sourceTimecode: FCPXMLSourceTimecode?
    public let audio: VideoAudioInfo?
    public let nativeSource: VideoSource?

    public init(sourceSHA256: String, width: Int, height: Int, frameIndex: VideoFrameIndex,
                decodedFirstPTS: RationalTime, decodedLastPTS: RationalTime,
                sourceTimecode: FCPXMLSourceTimecode?, audio: VideoAudioInfo?) {
        self.init(sourceSHA256: sourceSHA256, width: width, height: height, frameIndex: frameIndex,
                  decodedFirstPTS: decodedFirstPTS, decodedLastPTS: decodedLastPTS, sourceTimecode: sourceTimecode,
                  audio: audio, nativeSource: nil)
    }

    init(sourceSHA256: String, width: Int, height: Int, frameIndex: VideoFrameIndex,
         decodedFirstPTS: RationalTime, decodedLastPTS: RationalTime,
         sourceTimecode: FCPXMLSourceTimecode?, audio: VideoAudioInfo?, nativeSource: VideoSource?) {
        self.sourceSHA256 = sourceSHA256
        self.width = width
        self.height = height
        self.frameIndex = frameIndex
        self.decodedFirstPTS = decodedFirstPTS
        self.decodedLastPTS = decodedLastPTS
        self.sourceTimecode = sourceTimecode
        self.audio = audio
        self.nativeSource = nativeSource
    }
}

public enum FCPXMLTimelineMapper {
    public typealias PictureProbe = @Sendable (URL) async throws -> FCPXMLPictureEvidence

    public static func map(_ document: FCPXMLDocument) async throws -> FCPXMLTimeline {
        try await map(document, probe: FCPXMLNativePicture.inspect)
    }

    public static func map(_ document: FCPXMLDocument, probe: PictureProbe) async throws -> FCPXMLTimeline {
        try await map(document, probe: probe, archivedIDs: nil)
    }

    /// Revalidates timing and media while reusing every archived picture occurrence ID.
    public static func restore(_ document: FCPXMLDocument, occurrenceIDsByPath: [String: UUID],
                               expectedManagedDigests: [URL: String]) async throws -> FCPXMLTimeline {
        let picturePaths = Set(document.sequence.spine.filter { $0.kind == .assetClip }.map(\.elementPath))
        guard Set(occurrenceIDsByPath.keys) == picturePaths,
              Set(occurrenceIDsByPath.values).count == picturePaths.count,
              occurrenceIDsByPath.values.allSatisfy(UUIDv7.isValid) else {
            throw diagnostic(.schema, "The saved Final Cut occurrence IDs must correspond to every picture element.")
        }
        return try await map(document, probe: { url in
            try await FCPXMLNativePicture.inspect(url, expectedManagedDigest: expectedManagedDigests[url], validating: { _ in })
        }, archivedIDs: occurrenceIDsByPath)
    }

    private static func map(_ document: FCPXMLDocument, probe: PictureProbe,
                            archivedIDs: [String: UUID]?) async throws -> FCPXMLTimeline {
        let sequence = document.sequence
        let zero = try RationalTime(ticks: 0, timescale: 1)
        let origin = sequence.timecodeStart ?? zero
        var previousEnd = zero
        var mapped: [FCPXMLMappedItem] = []
        var pictures: [String: VerifiedPicture] = [:]
        var audioPastEnd: FCPXMLConnectedAudio?

        for item in sequence.spine {
            try Task.checkCancellation()
            do {
                let timelineStart = try item.offset.adding(sequence.spineOffset).subtracting(origin)
                let timelineRange = try extent(start: timelineStart, duration: item.duration)
                guard timelineStart.isAligned(to: sequence.frameDuration), item.duration.isAligned(to: sequence.frameDuration) else {
                    throw failure(.unsupportedFeature, "Primary offsets and durations must be on the sequence frame grid.", at: item)
                }
                guard timelineStart == previousEnd else {
                    let detail = timelineStart < previousEnd ? "Primary storyline items overlap or are out of order."
                        : "Primary storyline is missing an explicit gap."
                    throw failure(.schema, detail, at: item)
                }
                if let duration = sequence.duration, timelineRange.end > duration {
                    throw failure(.schema, "Primary storyline exceeds the declared sequence duration.", at: item)
                }
                previousEnd = timelineRange.end
                let audio = try item.connectedAudio.map { try mapAudio($0, document: document, parent: item, timelineStart: timelineStart) }
                for sound in audio {
                    if audioPastEnd.map({ $0.timelineRange.end < sound.timelineRange.end }) ?? true { audioPastEnd = sound }
                }

                var picture: FCPXMLPictureClip?
                if item.kind == .assetClip {
                    let asset = try referencedAsset(for: item, in: document)
                    let xmlRange = try xmlSourceRange(for: item, asset: asset)
                    let verified: VerifiedPicture
                    if let existing = pictures[asset.id] {
                        verified = existing
                    } else {
                        let evidence = try await probePicture(asset, item: item, probe: probe)
                        verified = try verify(evidence, asset: asset, document: document, item: item)
                        pictures[asset.id] = verified
                    }
                    let occurrenceID: UUID
                    if let archivedIDs {
                        guard let savedID = archivedIDs[item.elementPath] else {
                            throw failure(.schema, "The saved Final Cut picture occurrence ID is missing.", at: item)
                        }
                        occurrenceID = savedID
                    } else {
                        occurrenceID = UUIDv7.make()
                    }
                    picture = try mapPicture(item, clipInstanceID: occurrenceID, asset: asset, xmlRange: xmlRange, verified: verified)
                }
                mapped.append(FCPXMLMappedItem(item: item, timelineRange: timelineRange, picture: picture, connectedAudio: audio))
            } catch is FCPXMLTimeOverflow {
                throw failure(.limitExceeded, "Timing arithmetic exceeds the representable rational time range.", at: item)
            }
        }
        if let duration = sequence.duration, duration != previousEnd {
            throw failure(.schema, "Primary storyline does not cover the declared sequence duration.", at: sequence.spine.last)
        }
        if let audioPastEnd, audioPastEnd.timelineRange.end > previousEnd {
            throw failure(.schema, "Connected audio extends past the end of the sequence.", at: audioPastEnd.item)
        }
        return FCPXMLTimeline(document: document, originalXMLSHA256: ContentDigest.sha256(document.originalXML),
                              duration: previousEnd, spine: mapped,
                              pictureSources: pictures.mapValues(\.evidence))
    }

    private struct VerifiedPicture {
        let evidence: FCPXMLPictureEvidence
        let coverage: RationalRange

        func frameBoundary(_ time: RationalTime) -> Int? {
            let samples = evidence.frameIndex.samples
            if time == coverage.end { return samples.count }
            var lower = 0
            var upper = samples.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if samples[middle].pts < time { lower = middle + 1 }
                else { upper = middle }
            }
            return lower < samples.count && samples[lower].pts == time ? lower : nil
        }
    }

    private static func verify(_ evidence: FCPXMLPictureEvidence, asset: FCPXMLAsset, document: FCPXMLDocument,
                               item: FCPXMLTimelineItem) throws -> VerifiedPicture {
        let format = asset.formatID.flatMap { document.formats[$0] }
        guard let format, evidence.width == format.width, evidence.height == format.height else {
            throw failure(.mediaMismatch, "Native picture dimensions do not match the declared asset format.", at: item)
        }
        guard ContentDigest.isValid(evidence.sourceSHA256) else {
            throw failure(.mediaMismatch, "The native probe did not return a valid original-media digest.", at: item)
        }
        let index = evidence.frameIndex
        guard let first = index.samples.first, let last = index.samples.last,
              first.pts == evidence.decodedFirstPTS, last.pts == evidence.decodedLastPTS else {
            throw failure(.mediaMismatch, "The first and last decoded picture PTS do not match the native frame index.", at: item)
        }
        guard !index.isVariableFrameRate else {
            throw failure(.unsupportedFeature, "Native picture uses variable frame durations.", at: item,
                          action: "Use an explicitly approved constant-frame-rate source derivative.")
        }
        guard first.duration == document.sequence.frameDuration else {
            throw failure(.unsupportedFeature, "Native picture frame rate does not match the declared sequence rate.", at: item,
                          action: "Use an explicitly approved constant-frame-rate source derivative.")
        }
        var nextPTS = first.pts
        for (position, sample) in index.samples.enumerated() {
            guard sample.pts == nextPTS, sample.sampleIndex == position else {
                throw failure(.mediaMismatch, "The native frame index has missing, overlapping or misordered picture samples.", at: item)
            }
            nextPTS = try sample.pts.adding(first.duration)
        }
        if let timecode = evidence.sourceTimecode {
            let elapsed = try last.pts.subtracting(first.pts)
            guard timecode.first == asset.start, timecode.last == (try timecode.first.adding(elapsed)) else {
                throw failure(.mediaMismatch, "Native source timecode does not confirm the XML asset origin and picture coverage.", at: item)
            }
        } else if asset.start.ticks != 0 {
            throw failure(.mediaMismatch, "A nonzero XML asset origin requires verified native source timecode.", at: item)
        }
        return VerifiedPicture(evidence: evidence, coverage: try RationalRange(start: first.pts, end: nextPTS))
    }

    private static func mapPicture(_ item: FCPXMLTimelineItem, clipInstanceID: UUID,
                                   asset: FCPXMLAsset, xmlRange: RationalRange,
                                   verified: VerifiedPicture) throws -> FCPXMLPictureClip {
        if let format = item.attributes["tcFormat"], let timecode = verified.evidence.sourceTimecode,
           (format == "DF") != timecode.dropFrame {
            throw failure(.mediaMismatch, "Native source timecode format does not match the clip timecode format.", at: item)
        }
        if item.enabled, item.attributes["srcEnable"] != "video" {
            let audio = verified.evidence.audio
            guard audio?.channels == asset.audioChannels, audio?.sampleRate == asset.audioRate,
                  audio.map({ $0.supported && !$0.mixed }) ?? true else {
                throw failure(.mediaMismatch, "The native linked audio does not match the declared mono or stereo programme.", at: item)
            }
        }
        let trim = try xmlRange.start.subtracting(asset.start)
        let nativeStart = try verified.coverage.start.adding(trim)
        let sourceRange = try extent(start: nativeStart, duration: item.duration)
        guard sourceRange.start >= verified.coverage.start, sourceRange.end <= verified.coverage.end,
              let first = verified.frameBoundary(sourceRange.start), let end = verified.frameBoundary(sourceRange.end) else {
            throw failure(.mediaMismatch, "The mapped source edit falls outside native picture coverage or between frame boundaries.", at: item)
        }
        return FCPXMLPictureClip(clipInstanceID: clipInstanceID, assetID: asset.id, xmlSourceRange: xmlRange,
                                 sourceRange: sourceRange, sourceFrames: first..<end)
    }

    private static func mapAudio(_ item: FCPXMLTimelineItem, document: FCPXMLDocument, parent: FCPXMLTimelineItem,
                                 timelineStart: RationalTime) throws -> FCPXMLConnectedAudio {
        do {
            let asset = try referencedAsset(for: item, in: document)
            let sourceRange = try xmlSourceRange(for: item, asset: asset)
            let offsetFromParentStart = try item.offset.subtracting(parent.start)
            let timelineRange = try extent(start: timelineStart.adding(offsetFromParentStart), duration: item.duration)
            guard timelineRange.start.ticks >= 0 else {
                throw failure(.schema, "Connected audio starts before the sequence origin.", at: item)
            }
            return FCPXMLConnectedAudio(item: item, asset: asset, timelineRange: timelineRange, xmlSourceRange: sourceRange)
        } catch is FCPXMLTimeOverflow {
            throw failure(.limitExceeded, "Connected audio timing exceeds the representable rational time range.", at: item)
        }
    }

    private static func referencedAsset(for item: FCPXMLTimelineItem, in document: FCPXMLDocument) throws -> FCPXMLAsset {
        guard let id = item.assetID, let asset = document.assets[id] else {
            throw failure(.schema, "A timeline clip has no known asset.", at: item)
        }
        return asset
    }

    private static func xmlSourceRange(for item: FCPXMLTimelineItem, asset: FCPXMLAsset) throws -> RationalRange {
        let edit = try extent(start: item.start, duration: item.duration)
        let assetEnd = try asset.start.adding(asset.duration)
        guard edit.start >= asset.start, edit.end <= assetEnd else {
            throw failure(.schema, "The clip source edit falls outside the asset's declared XML range.", at: item)
        }
        return edit
    }

    private static func extent(start: RationalTime, duration: RationalTime) throws -> RationalRange {
        try RationalRange(start: start, end: start.adding(duration))
    }

    private static func probePicture(_ asset: FCPXMLAsset, item: FCPXMLTimelineItem,
                                     probe: PictureProbe) async throws -> FCPXMLPictureEvidence {
        guard case let .authorizedLocal(_, url) = asset.originalMedia else {
            throw failure(.mediaLocation, "The original picture must be relinked.", at: item,
                          action: "Select the original picture in an explicitly authorized media location.")
        }
        do {
            return try await probe(url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw failure(.mediaMismatch, "Native picture verification failed. \(error.localizedDescription)", at: item,
                          action: "Relink to a supported original or provide an approved CFR SDR derivative.")
        }
    }

    private static func failure(_ kind: FCPXMLDiagnostic.Kind, _ message: String, at item: FCPXMLTimelineItem?,
                                action: String? = nil) -> FCPXMLDiagnostic {
        let clip = item?.name.map { " Clip “\(displayXMLLabel($0))”." } ?? ""
        let asset = item?.assetID.map { " Asset “\(displayXMLLabel($0))”." } ?? ""
        return FCPXMLDiagnostic(kind: kind, elementPath: item?.elementPath, line: nil,
                                detail: message + clip + asset, action: action)
    }
}
