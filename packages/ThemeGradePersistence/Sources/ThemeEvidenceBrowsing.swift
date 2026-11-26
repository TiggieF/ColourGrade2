import Foundation
import ThemeGradeContracts

public enum SourceLuminance: String, CaseIterable, Sendable {
    case dark, mid, bright
}

public struct ApprovedOutcomeDetails: Identifiable, Equatable, Sendable {
    public let example: ApprovedExampleRecord
    public let source: AssetRecord?
    public let grade: GradeRecord?
    public let luminance: SourceLuminance?

    public var id: UUID { example.id }
    public var facets: Set<ReferenceFacet>? { grade?.referenceFacets }

    public func matches(mediaKind: MediaKind?, luminance: SourceLuminance?,
                        profile: ColorProfile?, facet: ReferenceFacet?) -> Bool {
        (mediaKind == nil || source?.mediaKind == mediaKind) &&
        (luminance == nil || self.luminance == luminance) &&
        (profile == nil || source?.profile == profile) &&
        (facet == nil || facet.map { facets?.contains($0) == true } == true)
    }
}

public struct ThemeEvidenceDetails: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: String
    public let scope: FeedbackScope
    public let actor: String
    public let explicit: Bool
    public let createdAt: String
    public let eventThemeVersionID: UUID
    public let projectID: UUID?
    public let projectName: String?
    public let clipID: UUID?
    public let shotID: UUID?
    public let regionID: UUID?
    public let sourceRange: RationalRange?
    public let source: AssetRecord?
    public let gradeID: UUID?
    public let grade: GradeRecord?
    public let leftGradeID: UUID?
    public let leftGrade: GradeRecord?
    public let rightGradeID: UUID?
    public let rightGrade: GradeRecord?
    public let approvedExample: ApprovedOutcomeDetails?
    public let reason: String?
    public let choice: ComparisonChoice?
    public let text: String?
    public let label: String?
    public let contextID: UUID?
    public let revokedEvidenceID: UUID?
    public let payloadAvailable: Bool
}

extension ProjectCoordinator {
    public func approvedOutcomeDetails(themeID: UUID, versionID: UUID) throws -> [ApprovedOutcomeDetails] {
        try locked {
            try approvedExamples(themeID: themeID, versionID: versionID).map(outcomeDetails)
        }
    }

    private func outcomeDetails(_ example: ApprovedExampleRecord) -> ApprovedOutcomeDetails {
        let descriptor = try? jsonArtifact(example.descriptorDigest).objectValue
        let luminance = descriptor?["extractor_version"]?.stringValue == "tg-source-descriptor-1" ?
            descriptor?["source_mean_luminance_class"]?.stringValue.flatMap(SourceLuminance.init(rawValue:)) : nil
        return ApprovedOutcomeDetails(example: example, source: try? asset(id: example.sourceAssetID),
                                      grade: try? grade(id: example.gradeID), luminance: luminance)
    }

    public func themeEvidenceDetails(themeID: UUID, versionID: UUID) throws -> [ThemeEvidenceDetails] {
        try locked {
            _ = try requireThemeVersion(versionID, themeID: themeID)
            let rows = try db.query("""
                SELECT f.*, c.source_asset_id, p.name AS project_name, e.id AS example_id
                FROM theme_feedback_members m
                JOIN feedback_events f ON f.id=m.feedback_event_id AND f.theme_id=m.theme_id
                LEFT JOIN clip_instances c ON c.id=f.clip_instance_id
                LEFT JOIN projects p ON p.id=f.project_id
                LEFT JOIN approved_examples e ON e.theme_id=m.theme_id AND e.approval_event_id=f.id AND EXISTS (
                    SELECT 1 FROM theme_example_members x WHERE x.theme_id=m.theme_id AND x.theme_version_id=m.theme_version_id
                        AND x.approved_example_id=e.id
                )
                WHERE m.theme_id=? AND m.theme_version_id=? ORDER BY f.created_at,f.id
                """, [.uuid(themeID), .uuid(versionID)])
            let outcomes = Dictionary(uniqueKeysWithValues:
                try approvedOutcomeDetails(themeID: themeID, versionID: versionID).map { ($0.id, $0) })
            return try rows.map { row in
                let kind = try row.text("kind")
                guard let scope = try FeedbackScope(rawValue: row.text("scope")) else {
                    throw PersistenceError.corrupt("Invalid theme evidence scope")
                }
                let payloadDigest = try row.text("payload_sha256")
                let payload = try? jsonArtifact(payloadDigest).objectValue
                let range: RationalRange?
                if let scale = row["timescale"].integer {
                    range = try RationalRange(
                        start: RationalTime(ticks: row.int("start_ticks"), timescale: Int32(scale)),
                        end: RationalTime(ticks: row.int("end_ticks"), timescale: Int32(scale)))
                } else {
                    range = nil
                }
                let gradeID = row["grade_version_id"].id
                let leftID = payload?["left_grade_version_id"]?.uuidValue
                let rightID = payload?["right_grade_version_id"]?.uuidValue
                return try ThemeEvidenceDetails(
                    id: row.id("id"), kind: kind, scope: scope, actor: row.text("actor"),
                    explicit: row.int("explicit") == 1, createdAt: row.text("created_at"),
                    eventThemeVersionID: row.id("theme_version_id"), projectID: row["project_id"].id,
                    projectName: row["project_name"].string, clipID: row["clip_instance_id"].id, shotID: row["shot_id"].id,
                    regionID: row["region_id"].id, sourceRange: range,
                    source: row["source_asset_id"].id.flatMap { try? asset(id: $0) },
                    gradeID: gradeID, grade: gradeID.flatMap { try? grade(id: $0) },
                    leftGradeID: leftID, leftGrade: leftID.flatMap { try? grade(id: $0) },
                    rightGradeID: rightID, rightGrade: rightID.flatMap { try? grade(id: $0) },
                    approvedExample: row["example_id"].id.flatMap { outcomes[$0] },
                    reason: payload?["reason_text"]?.stringValue,
                    choice: payload?["choice"]?.stringValue.flatMap(ComparisonChoice.init(rawValue:)),
                    text: payload?["text"]?.stringValue, label: payload?["label"]?.stringValue,
                    contextID: payload?["context_id"]?.uuidValue,
                    revokedEvidenceID: payload?["target_feedback_id"]?.uuidValue,
                    payloadAvailable: payload != nil)
            }
        }
    }
}
