import Foundation
import ThemeGradeContracts

public enum PersistenceError: Error, LocalizedError, Equatable {
    case invalid(String)
    case missing(String)
    case corrupt(String)
    case conflict(String)
    case stale(expected: Int64, actual: Int64)
    case database(String)
    case version(Int64)
    case diskFull

    public var errorDescription: String? {
        switch self {
        // Reasons written as whole sentences are meant for people and read better without a prefix.
        case let .invalid(reason): Self.sentence(reason) ? reason : "Invalid request: \(reason)"
        case let .missing(reason): Self.sentence(reason) ? reason : "Missing data: \(reason)"
        case let .corrupt(reason): "Integrity check failed: \(reason)"
        case .conflict("E_STALE_CONTEXT"):
            "The photo, video or project changed while this was being prepared, so it wasn’t applied. Try again."
        case .conflict("IDEMPOTENCY_MISMATCH"):
            "This action was already started with different details, so it wasn’t repeated. Try again."
        case let .conflict(reason): Self.sentence(reason) ? reason : "The request conflicts with saved data: \(reason)"
        case let .stale(expected, actual):
            "The project changed while this was running (revision \(expected) → \(actual)), so nothing was saved. Try again."
        case let .database(reason): "Database error: \(reason)"
        case let .version(version): "Database version \(version) requires a compatible app. This database was left unchanged."
        case .diskFull: "There is insufficient disk space."
        }
    }

    private static func sentence(_ reason: String) -> Bool {
        guard let first = reason.first, first.isUppercase else { return false }
        return reason.hasSuffix(".") || reason.hasSuffix("…") || reason.hasSuffix("?")
    }
}

public struct ThemeRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let currentVersionID: UUID
    public let metadataRevision: Int64
    public let archived: Bool
}

public struct ProjectRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let themeID: UUID
    public let themeVersionID: UUID
    public let activeReferenceSelectionID: UUID?
    public let revision: Int64
}

public struct StillAssetInput: Sendable {
    public let id: UUID
    public let clipID: UUID
    public let url: URL
    public let width: Int
    public let height: Int
    public let profile: ColorProfile
    public let orientation: Int
    public let managed: Bool
    public let declaredProfile: Bool
    public let typeIdentifier: String?
    public let bitDepth: Int?
    public let iccDigest: String?
    public let expectedSourceDigest: String?
    package var development: Data?

    public init(id: UUID = UUIDv7.make(), clipID: UUID = UUIDv7.make(), url: URL,
                width: Int, height: Int, profile: ColorProfile, orientation: Int = 1,
                managed: Bool = false, declaredProfile: Bool = false, typeIdentifier: String? = nil,
                bitDepth: Int? = nil, iccDigest: String? = nil, expectedSourceDigest: String? = nil) {
        self.id = id
        self.clipID = clipID
        self.url = url
        self.width = width
        self.height = height
        self.profile = profile
        self.orientation = orientation
        self.managed = managed
        self.declaredProfile = declaredProfile
        self.typeIdentifier = typeIdentifier
        self.bitDepth = bitDepth
        self.iccDigest = iccDigest
        self.expectedSourceDigest = expectedSourceDigest
    }
}

public enum MediaKind: String, Codable, Sendable {
    case still, video
}

public struct VideoAssetInput: Sendable {
    public let id: UUID
    public let clipID: UUID
    public let url: URL
    public let width: Int
    public let height: Int
    public let sourceStart: RationalTime
    public let sourceEnd: RationalTime
    public let frameIndex: Data
    public let codec: String
    public let bitDepth: Int
    public let orientation: Int
    public let profile: ColorProfile
    public let typeIdentifier: String?
    public let expectedSourceDigest: String?
    public let expectedByteLength: Int64?
    /// How the file stores its colours. Ordinary video needs no entry, as in libraries from before N28.
    public var colorFormat = AssetRecord.ordinaryColorFormat
    package var development: Data?

    public init(id: UUID = UUIDv7.make(), clipID: UUID = UUIDv7.make(), url: URL, width: Int, height: Int,
                sourceStart: RationalTime, sourceEnd: RationalTime, frameIndex: Data, codec: String,
                bitDepth: Int, orientation: Int = 1, profile: ColorProfile = .rec709, typeIdentifier: String? = nil,
                expectedSourceDigest: String? = nil, expectedByteLength: Int64? = nil) {
        self.id = id
        self.clipID = clipID
        self.url = url
        self.width = width
        self.height = height
        self.sourceStart = sourceStart
        self.sourceEnd = sourceEnd
        self.frameIndex = frameIndex
        self.codec = codec
        self.bitDepth = bitDepth
        self.orientation = orientation
        self.profile = profile
        self.typeIdentifier = typeIdentifier
        self.expectedSourceDigest = expectedSourceDigest
        self.expectedByteLength = expectedByteLength
    }
}

public struct AssetRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sha256: String
    public let byteLength: Int64
    public let probeDigest: String
    public let name: String
    public let profile: ColorProfile
    public let width: Int
    public let height: Int
    public let orientation: Int
    public let mediaKind: MediaKind
    public let frameIndexDigest: String?
    public let sourceRange: RationalRange?
    /// The format a video's colours are restored from: the person's choice, or else what was recognised at import.
    public var colorFormat = AssetRecord.ordinaryColorFormat
    /// What was recognised at import, whatever was chosen later.
    public var recognisedColorFormat = AssetRecord.ordinaryColorFormat
    /// Someone has chosen the format, so nothing needs to be suggested any more.
    public var hasChosenColorFormat = false
    /// A photo that is converted to sRGB each time it is opened: the checksum its pixels had at import (N23).
    public var convertedPixels: String?

    public static let ordinaryColorFormat = "rec709"
}

public struct ClipRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let projectID: UUID
    public let sourceAssetID: UUID
    public let mappingID: UUID
    public let workingGradeID: UUID
    public let acceptedGradeID: UUID?
    public let acceptedFeedbackID: UUID?
}

public struct GradeRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let clipID: UUID
    public let sourceAssetID: UUID
    public let mappingID: UUID
    public let parentID: UUID?
    public let themeID: UUID
    public let themeVersionID: UUID
    public let recipeDigest: String
    public let technicalFingerprint: String
    public let label: String
    public let provenance: String
    public let referenceFacets: Set<ReferenceFacet>?
    public let createdAt: String
}

public struct CommandReceipt: Codable, Equatable, Sendable {
    public let commandID: UUID
    public let commandDigest: String
    public let projectID: UUID?
    public let beforeRevision: Int64?
    public let afterRevision: Int64?
    public let affectedIDs: [UUID]
    public let committedAt: String
    let bindings: [String: UUID]
    let candidateBindings: [String: UUID]

    public var sourceAssetID: UUID? { bindings["source_asset"] }
    public var clipID: UUID? { bindings["clip"] }
    public var gradeID: UUID? { bindings["grade"] }
    public var appearanceLockID: UUID? { bindings["appearance_lock"] }
    public var regionID: UUID? { bindings["region"] }
    public var maskRevisionID: UUID? { bindings["mask_revision"] }
    public var feedbackID: UUID? { bindings["feedback"] }
    public var themeID: UUID? { bindings["theme"] }
    public var themeVersionID: UUID? { bindings["theme_version"] }
    public var referenceSelectionID: UUID? { bindings["reference_selection"] }
    public var candidateGrades: [UUID: UUID] {
        Dictionary(uniqueKeysWithValues: candidateBindings.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
    }
}

public struct ProposedGrade: Sendable {
    public let id: UUID
    public let recipe: RecipeV1
    public let label: String

    public init(id: UUID = UUIDv7.make(), recipe: RecipeV1, label: String) {
        self.id = id
        self.recipe = recipe
        self.label = label
    }
}

public enum FeedbackScope: String, Codable, Sendable {
    case region, shot, project, theme
}

public enum ComparisonChoice: String, Codable, Sendable {
    case left, right, tie, neither
}

public struct FeedbackRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: String
    public let scope: FeedbackScope
    public let gradeID: UUID?
    public let themeID: UUID
    public let themeVersionID: UUID
    public let payloadDigest: String
}

public struct ApprovedExampleRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let themeID: UUID
    public let gradeID: UUID
    public let sourceAssetID: UUID
    public let sourcePreviewDigest: String
    public let resultPreviewDigest: String
    public let descriptorDigest: String
}

public struct ReferenceInput: Sendable {
    public let id: UUID
    public let sourceAssetID: UUID
    public let imagePNG: Data
    public let width: Int
    public let height: Int
    public let facets: [String]
    public let strength: Double
    public let sampleIndex: Int?

    public init(id: UUID = UUIDv7.make(), sourceAssetID: UUID, imagePNG: Data,
                width: Int, height: Int, facets: [String] = allFacets, strength: Double = 1, sampleIndex: Int? = nil) {
        self.id = id
        self.sourceAssetID = sourceAssetID
        self.imagePNG = imagePNG
        self.width = width
        self.height = height
        self.facets = facets
        self.strength = strength
        self.sampleIndex = sampleIndex
    }

    public static let allFacets = ["palette", "exposure", "contrast", "shadow_depth", "highlight_softness", "saturation"]
}

public struct SelectedReferenceRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceAssetID: UUID
    public let imageDigest: String
    public let width: Int
    public let height: Int
    public let facets: [String]
    public let strength: Double
    public let mediaKind: MediaKind
    public let sampleIndex: Int?
    public let sourceTime: RationalTime?
    public let frameIndexDigest: String?
}

public struct RememberResult: Equatable, Sendable {
    public enum State: String, Sendable {
        case running, pendingAdoption = "pending_adoption", pendingPredecessor = "pending_predecessor", succeeded, failed
    }

    public let macroID: UUID
    public let state: State
    public let nextStep: Int
    public let themeVersionID: UUID?
    public let projectRevision: Int64
}

public struct ThemeRuleInput: Codable, Equatable, Sendable {
    public let target: String
    public let preference: String
    public let mediaKind: String?
    public let luminance: String?
    public let sourceProfileID: ColorProfile?
    public let tags: [String]
    public let precedence: Int
    public let parameterPath: String?
    public let constraintOperator: String?
    public let constraintValue: Double?

    public init(target: String, preference: String, mediaKind: String? = nil,
                luminance: String? = nil, sourceProfileID: ColorProfile? = nil,
                tags: [String] = [], precedence: Int = 0, parameterPath: String? = nil,
                constraintOperator: String? = nil, constraintValue: Double? = nil) {
        self.target = target
        self.preference = preference
        self.mediaKind = mediaKind
        self.luminance = luminance
        self.sourceProfileID = sourceProfileID
        self.tags = tags
        self.precedence = precedence
        self.parameterPath = parameterPath
        self.constraintOperator = constraintOperator
        self.constraintValue = constraintValue
    }
}

public struct ThemeRuleRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let confirmationID: UUID
    public let input: ThemeRuleInput
    public let copiedFromThemeID: UUID?
    public let copiedFromRuleID: UUID?
}

public struct JobTicket: Codable, Equatable, Sendable {
    public let jobID: UUID
    public let attemptID: UUID
    public let projectID: UUID?
    public let projectRevision: Int64?
    public let method: String
}

public enum JobState: String, Codable, Sendable {
    case queued, running, succeeded, failed, cancelled, interrupted, stale
    case cancelRequested = "cancel_requested"

    public var terminal: Bool {
        switch self {
        case .succeeded, .failed, .cancelled, .interrupted, .stale: true
        default: false
        }
    }
}

extension CommandReceipt {
    private enum ReceiptKey: String, CodingKey {
        case schemaVersion = "schema_version", commandID = "command_id", commandDigest = "command_digest", status
        case projectID = "project_id", beforeRevision = "before_revision", afterRevision = "after_revision"
        case affectedIDs = "affected_entity_ids", committedAt = "committed_at", bindings, candidateBindings = "candidate_bindings"
    }

    private enum EarlierKey: String, CodingKey {
        case commandID, commandDigest, projectID, beforeRevision, afterRevision, affectedIDs, committedAt
        case bindings, candidateBindings
    }

    public var status: String { "committed" }

    public init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: ReceiptKey.self)
        if row.contains(.schemaVersion) {
            guard try row.decode(String.self, forKey: .schemaVersion) == "1.0.0",
                  try row.decode(String.self, forKey: .status) == "committed" else {
                throw PersistenceError.corrupt("Invalid command receipt version or status")
            }
            func parseRevision(_ key: ReceiptKey) throws -> Int64? {
                guard let value = try row.decodeIfPresent(String.self, forKey: key) else { return nil }
                guard let revision = Int64(value), revision >= 0, String(revision) == value else {
                    throw PersistenceError.corrupt("Invalid command receipt revision")
                }
                return revision
            }
            commandID = try UUIDv7.parse(row.decode(String.self, forKey: .commandID))
            commandDigest = try row.decode(String.self, forKey: .commandDigest)
            projectID = try row.decodeIfPresent(String.self, forKey: .projectID).map(UUIDv7.parse)
            beforeRevision = try parseRevision(.beforeRevision)
            afterRevision = try parseRevision(.afterRevision)
            affectedIDs = try row.decode([String].self, forKey: .affectedIDs).map(UUIDv7.parse)
            committedAt = try row.decode(String.self, forKey: .committedAt)
            bindings = try row.decode([String: String].self, forKey: .bindings).mapValues(UUIDv7.parse)
            candidateBindings = try row.decode([String: String].self, forKey: .candidateBindings).mapValues(UUIDv7.parse)
        } else {
            // Development databases from the first persistence build used Swift property names.
            let earlier = try decoder.container(keyedBy: EarlierKey.self)
            commandID = try earlier.decode(UUID.self, forKey: .commandID)
            commandDigest = try earlier.decode(String.self, forKey: .commandDigest)
            projectID = try earlier.decodeIfPresent(UUID.self, forKey: .projectID)
            beforeRevision = try earlier.decodeIfPresent(Int64.self, forKey: .beforeRevision)
            afterRevision = try earlier.decodeIfPresent(Int64.self, forKey: .afterRevision)
            affectedIDs = try earlier.decode([UUID].self, forKey: .affectedIDs)
            committedAt = try earlier.decode(String.self, forKey: .committedAt)
            bindings = try earlier.decode([String: UUID].self, forKey: .bindings)
            candidateBindings = try earlier.decode([String: UUID].self, forKey: .candidateBindings)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: ReceiptKey.self)
        func lower(_ id: UUID) -> String { id.uuidString.lowercased() }
        try fields.encode("1.0.0", forKey: .schemaVersion)
        try fields.encode(status, forKey: .status)
        try fields.encode(lower(commandID), forKey: .commandID)
        try fields.encode(commandDigest, forKey: .commandDigest)
        try fields.encode(projectID.map(lower), forKey: .projectID)
        try fields.encode(beforeRevision.map(String.init), forKey: .beforeRevision)
        try fields.encode(afterRevision.map(String.init), forKey: .afterRevision)
        try fields.encode(affectedIDs.map(lower), forKey: .affectedIDs)
        try fields.encode(committedAt, forKey: .committedAt)
        try fields.encode(bindings.mapValues(lower), forKey: .bindings)
        try fields.encode(candidateBindings.mapValues(lower), forKey: .candidateBindings)
    }
}
