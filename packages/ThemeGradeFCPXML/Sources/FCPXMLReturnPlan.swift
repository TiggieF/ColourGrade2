import Foundation
import ThemeGradeContracts
import ThemeGradeMedia

public struct FCPXMLReturnGrade: Sendable {
    public let gradeID: UUID
    public let recipeSHA256: String
    public let requestedHandles: RationalTime

    public init(gradeID: UUID, recipeSHA256: String, requestedHandles: RationalTime) {
        self.gradeID = gradeID
        self.recipeSHA256 = recipeSHA256
        self.requestedHandles = requestedHandles
    }
}

public struct FCPXMLReplacementBinding: Codable, Equatable, Sendable {
    public let clipInstanceID: UUID
    public let sourceAssetID: String
    public let sourceSHA256: String
    public let gradeID: UUID
    public let recipeSHA256: String
    public let handles: VideoHandlePlan
}

public struct FCPXMLReturnPlan: Sendable {
    let timeline: FCPXMLTimeline
    public let exportVersion: Int
    public let bindings: [FCPXMLReplacementBinding]

    public var originalXMLSHA256: String { timeline.originalXMLSHA256 }

    public init(timeline: FCPXMLTimeline, exportVersion: Int, grades: [UUID: FCPXMLReturnGrade]) throws {
        let pictures = timeline.spine.compactMap(\.picture)
        guard exportVersion > 0, !pictures.isEmpty,
              Set(pictures.map(\.clipInstanceID)) == Set(grades.keys) else {
            throw diagnostic(.input, "Return requires a positive export version and a grade for every picture occurrence.")
        }

        var bindings: [FCPXMLReplacementBinding] = []
        for mapped in timeline.spine {
            guard let picture = mapped.picture else { continue }
            guard let grade = grades[picture.clipInstanceID], UUIDv7.isValid(grade.gradeID),
                  ContentDigest.isValid(grade.recipeSHA256), let source = timeline.pictureSources[picture.assetID] else {
                throw returnDiagnostic(.input, "A valid frozen grade and original picture are required.", at: mapped.item)
            }
            let handles: VideoHandlePlan
            do {
                handles = try VideoHandlePlan(index: source.frameIndex, editedRange: picture.sourceRange,
                                              requested: grade.requestedHandles)
            } catch {
                throw returnDiagnostic(.mediaMismatch, "Cannot plan replacement handles. \(error.localizedDescription)", at: mapped.item)
            }
            bindings.append(FCPXMLReplacementBinding(clipInstanceID: picture.clipInstanceID, sourceAssetID: picture.assetID,
                sourceSHA256: source.sourceSHA256, gradeID: grade.gradeID, recipeSHA256: grade.recipeSHA256, handles: handles))
        }
        self.timeline = timeline
        self.exportVersion = exportVersion
        self.bindings = bindings
    }
}

public struct FCPXMLReplacementAudio: Codable, Equatable, Sendable {
    public let sampleRate: Int
    public let channels: Int
    public let samples: Int64
    public let startRoundingDisplacement: RationalTime
    public let endRoundingDisplacement: RationalTime

    public init(sampleRate: Int, channels: Int, samples: Int64, startRoundingDisplacement: RationalTime,
                endRoundingDisplacement: RationalTime) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.samples = samples
        self.startRoundingDisplacement = startRoundingDisplacement
        self.endRoundingDisplacement = endRoundingDisplacement
    }
}

/// Evidence supplied by the renderer for the exact frozen binding it rendered.
public struct FCPXMLRenderedReplacement: Codable, Equatable, Sendable {
    public let binding: FCPXMLReplacementBinding
    public let mediaURL: URL
    public let mediaSHA256: String
    public let presentationRange: RationalRange
    public let audio: FCPXMLReplacementAudio?

    public init(binding: FCPXMLReplacementBinding, mediaURL: URL, mediaSHA256: String,
                presentationRange: RationalRange, audio: FCPXMLReplacementAudio?) {
        self.binding = binding
        self.mediaURL = mediaURL
        self.mediaSHA256 = mediaSHA256
        self.presentationRange = presentationRange
        self.audio = audio
    }
}

func returnDiagnostic(_ kind: FCPXMLDiagnostic.Kind, _ detail: String, at item: FCPXMLTimelineItem) -> FCPXMLDiagnostic {
    let clip = item.name.map { " Clip “\(displayXMLLabel($0))”." } ?? ""
    return FCPXMLDiagnostic(kind: kind, elementPath: item.elementPath, line: nil, detail: detail + clip, action: nil)
}
