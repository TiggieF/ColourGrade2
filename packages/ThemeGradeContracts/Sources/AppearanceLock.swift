import Foundation

public struct AppearanceLockV1: Codable, Equatable, Identifiable, Sendable {
    public enum Enforcement: String, Codable, Sendable {
        case restoreBaseline = "restore_baseline"
    }

    public let id: UUID
    public let maskTrackID: UUID
    public let maskRevisionDigest: String
    public let sourceRange: RationalRange
    public let baselineGradeVersionID: UUID
    public let baselineRecipeDigest: String
    public let enforcement: Enforcement

    public init(id: UUID, maskTrackID: UUID, maskRevisionDigest: String, sourceRange: RationalRange,
                baselineGradeVersionID: UUID, baselineRecipeDigest: String) {
        self.id = id
        self.maskTrackID = maskTrackID
        self.maskRevisionDigest = maskRevisionDigest
        self.sourceRange = sourceRange
        self.baselineGradeVersionID = baselineGradeVersionID
        self.baselineRecipeDigest = baselineRecipeDigest
        enforcement = .restoreBaseline
    }

    func validated() throws {
        guard UUIDv7.isValid(id), UUIDv7.isValid(maskTrackID), UUIDv7.isValid(baselineGradeVersionID),
              ContentDigest.isValid(maskRevisionDigest), ContentDigest.isValid(baselineRecipeDigest) else {
            throw ContractError.invalid("Invalid appearance-lock identity or digest.")
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id = "lock_id", track = "mask_track_id", revision = "mask_revision_digest", range = "source_range"
        case baseline = "baseline_grade_version_id", recipe = "baseline_recipe_digest", enforcement
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.strictContainer(Set(CodingKeys.allCases.map(\.rawValue)))
        func decode<T: Decodable>(_ type: T.Type, _ key: CodingKeys) throws -> T {
            try fields.decode(type, forKey: Field(key.rawValue))
        }
        _ = try decode(Enforcement.self, .enforcement)
        try self.init(id: UUIDv7.parse(decode(String.self, .id)),
                      maskTrackID: UUIDv7.parse(decode(String.self, .track)),
                      maskRevisionDigest: decode(String.self, .revision),
                      sourceRange: decode(RationalRange.self, .range),
                      baselineGradeVersionID: UUIDv7.parse(decode(String.self, .baseline)),
                      baselineRecipeDigest: decode(String.self, .recipe))
        try validated()
    }

    public func encode(to encoder: Encoder) throws {
        try validated()
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id.uuidString.lowercased(), forKey: .id)
        try fields.encode(maskTrackID.uuidString.lowercased(), forKey: .track)
        try fields.encode(maskRevisionDigest, forKey: .revision)
        try fields.encode(sourceRange, forKey: .range)
        try fields.encode(baselineGradeVersionID.uuidString.lowercased(), forKey: .baseline)
        try fields.encode(baselineRecipeDigest, forKey: .recipe)
        try fields.encode(enforcement, forKey: .enforcement)
    }
}
