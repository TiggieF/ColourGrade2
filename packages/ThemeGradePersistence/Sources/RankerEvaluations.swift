import Foundation
import ThemeGradeContracts
import ThemeGradePlanning

public enum RankerEvaluationStatus: String, Sendable {
    case insufficientEvidence = "insufficient_evidence"
    case rejected
}

public struct RankerEvaluationRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let themeID: UUID
    public let trainingThemeVersionID: UUID
    public let modelDigest: String
    public let reportDigest: String
    public let status: RankerEvaluationStatus
}

public struct RankerEvaluationCompletion: Sendable {
    public let state: JobState
    public let record: RankerEvaluationRecord?
}

struct PendingRankerFixtureEvaluation {
    let ticket: JobTicket
    let themeID: UUID
    let versionID: UUID
    let manifest: Data
    let snapshot: Data
}

extension ProjectCoordinator {
    /// Preserve an offline fixture result for inspection. The worker and registry both hold this path inactive.
    public func evaluateRankerFixture(
        themeID: UUID, expectedVersionID: UUID, manifest: Data,
        trainingGroups: [UUID], validationGroups: [UUID], worker: WorkerClient
    ) throws -> RankerEvaluationCompletion {
        let pending = try beginRankerFixtureEvaluation(themeID: themeID, expectedVersionID: expectedVersionID,
            manifest: manifest, trainingGroups: trainingGroups, validationGroups: validationGroups)
        do {
            let result = try worker.runPreferenceFixture(
                jobID: pending.ticket.jobID, attemptID: pending.ticket.attemptID, themeID: themeID,
                versionID: expectedVersionID, manifest: manifest,
                trainingGroups: trainingGroups, validationGroups: validationGroups
            )
            try Task.checkCancellation()
            return try completeRankerFixtureEvaluation(pending, result: result)
        } catch is CancellationError {
            _ = try cancelJob(pending.ticket)
            _ = try finishJob(pending.ticket)
            throw CancellationError()
        } catch {
            _ = try finishJob(pending.ticket, error: "Preference fixture worker failed")
            throw error
        }
    }

    public func rankerEvaluations(themeID: UUID) throws -> [RankerEvaluationRecord] {
        try locked {
            _ = try theme(id: themeID)
            return try db.query("SELECT * FROM preference_models WHERE theme_id=? ORDER BY created_at DESC,id",
                                [.uuid(themeID)]).compactMap(rankerEvaluation)
        }
    }

    func beginRankerFixtureEvaluation(
        themeID: UUID, expectedVersionID: UUID, manifest: Data, trainingGroups: [UUID], validationGroups: [UUID]
    ) throws -> PendingRankerFixtureEvaluation {
        guard !manifest.isEmpty, manifest.count <= 4 * 1024 * 1024,
              trainingGroups.count + validationGroups.count <= 4096 else {
            throw PersistenceError.invalid("Preference fixture exceeds the native job budget")
        }
        let fields: [String: JSONValue] = [
            "schema_version": .string("1.0.0"),
            "theme_id": .uuid(themeID), "theme_version_id": .uuid(expectedVersionID),
            "manifest_base64": .string(manifest.base64EncodedString()),
            "train_groups": .array(trainingGroups.map(JSONValue.uuid)),
            "validation_groups": .array(validationGroups.map(JSONValue.uuid))
        ]
        // Later feedback cannot change a job's serialized inputs.
        let snapshot = try CanonicalJSON.encode(JSONValue.object(fields))
        let ticket = try createJob(projectID: nil, expectedRevision: nil, method: "preference.train",
                                   input: snapshot, start: true) { _ in
            guard try self.theme(id: themeID).currentVersionID == expectedVersionID else {
                throw PersistenceError.conflict("E_STALE_CONTEXT")
            }
        }
        return PendingRankerFixtureEvaluation(ticket: ticket, themeID: themeID, versionID: expectedVersionID,
                                             manifest: manifest, snapshot: snapshot)
    }

    func completeRankerFixtureEvaluation(
        _ pending: PendingRankerFixtureEvaluation, result: JSONValue
    ) throws -> RankerEvaluationCompletion {
        let ticket = pending.ticket
        return try locked {
            try db.transaction {
                let live = try jobState(ticket)
                if live.terminal && live != .succeeded { return RankerEvaluationCompletion(state: live, record: nil) }
                guard ticket.method == "preference.train", ticket.projectID == nil,
                      try jobInput(ticket) == pending.snapshot else {
                    throw PersistenceError.conflict("Preference worker snapshot does not match its job")
                }
                let now = Self.timestamp()
                if live == .cancelRequested {
                    try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .cancelled, now: now)
                    return RankerEvaluationCompletion(state: .cancelled, record: nil)
                }
                if live != .succeeded, try theme(id: pending.themeID).currentVersionID != pending.versionID {
                    try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .stale, now: now)
                    return RankerEvaluationCompletion(state: .stale, record: nil)
                }

                let output = try RankerFixtureArtifacts(result: result, pending: pending)
                if live == .succeeded {
                    let row = try required("SELECT * FROM preference_models WHERE id=? AND theme_id=?",
                                           [.uuid(ticket.jobID), .uuid(pending.themeID)], label: "Ranker job result")
                    guard let record = try rankerEvaluation(row), record.status == output.status,
                          record.modelDigest == ContentDigest.sha256(output.model),
                          record.reportDigest == ContentDigest.sha256(output.report) else {
                        throw PersistenceError.conflict("Preference worker result changed on retry")
                    }
                    return RankerEvaluationCompletion(state: live, record: record)
                }
                guard live == .running else { throw PersistenceError.conflict("Preference job is not running") }

                let evidenceDigest = try register(pending.manifest, mediaType: "application/json",
                                                  role: "preference_fixture_manifest", at: now)
                let modelDigest = try register(output.model, mediaType: "application/json", role: "preference_model", at: now)
                let reportDigest = try register(output.report, mediaType: "application/json", role: "preference_evaluation", at: now)
                try edge(reportDigest, evidenceDigest, role: "preference_fixture_manifest")
                try edge(reportDigest, modelDigest, role: "preference_model")
                try db.execute("""
                    INSERT INTO preference_models(id,theme_id,training_theme_version_id,algorithm_id,
                        artifact_sha256,evaluation_sha256,result_status,seed,created_at)
                    VALUES(?,?,?,'tg-pref-logistic-1',?,?,?,1729,?)
                    """, [.uuid(ticket.jobID), .uuid(pending.themeID), .uuid(pending.versionID), .text(modelDigest),
                          .text(reportDigest), .text(output.status.rawValue), .text(now)])
                try faultInjector?(.beforeCommandCommit)
                try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .succeeded, now: now, output: reportDigest)
                let record = RankerEvaluationRecord(id: ticket.jobID, themeID: pending.themeID,
                    trainingThemeVersionID: pending.versionID, modelDigest: modelDigest, reportDigest: reportDigest,
                    status: output.status)
                return RankerEvaluationCompletion(state: .succeeded, record: record)
            }
        }
    }

    private func rankerEvaluation(_ row: SQLRow) throws -> RankerEvaluationRecord? {
        guard let status = try RankerEvaluationStatus(rawValue: row.text("result_status")) else { return nil }
        return try RankerEvaluationRecord(id: row.id("id"), themeID: row.id("theme_id"),
            trainingThemeVersionID: row.id("training_theme_version_id"), modelDigest: row.text("artifact_sha256"),
            reportDigest: row.text("evaluation_sha256"), status: status)
    }
}

private struct RankerFixtureArtifacts {
    let status: RankerEvaluationStatus
    let model: Data
    let report: Data

    init(result: JSONValue, pending: PendingRankerFixtureEvaluation) throws {
        guard result["schema_version"] == .string("1.0.0"),
              result["job_id"] == .uuid(pending.ticket.jobID), result["attempt_id"] == .uuid(pending.ticket.attemptID),
              result["input_sha256"] == .string(ContentDigest.sha256(pending.manifest)),
              let rawStatus = result["result_status"]?.stringValue,
              let status = RankerEvaluationStatus(rawValue: rawStatus) else {
            throw PersistenceError.invalid("Preference worker result has an unexpected scope or status")
        }
        let model = try Self.decodeArtifact(result["model_artifact"], role: "model")
        let report = try Self.decodeArtifact(result["report_artifact"], role: "metrics")
        let modelBox = try CanonicalJSON.decode(JSONValue.self, from: model)
        let reportBox = try CanonicalJSON.decode(JSONValue.self, from: report)
        for document in [modelBox, reportBox] {
            guard document["schema_version"] == .string("1.0.0"), document["theme_id"] == .uuid(pending.themeID),
                  document["training_theme_version_id"] == .uuid(pending.versionID) else {
                throw PersistenceError.invalid("Preference artifact belongs to another theme version")
            }
        }
        guard let evidence = modelBox["evidence_sha256"]?.stringValue, ContentStore.isDigest(evidence),
              modelBox["algorithm"] == .string("tg-pref-logistic-1"), modelBox["seed"] == .number(1729),
              reportBox["evidence_sha256"] == .string(evidence),
              reportBox["model_sha256"] == .string(ContentDigest.sha256(model)),
              reportBox["evidence_provenance"] == .string("direct_feature_fixture"),
              reportBox["result_status"] == .string(rawStatus), reportBox["activation_eligible"] == .bool(false),
              reportBox["failures"]?.arrayValue?.contains(.string("SYNTHETIC_EVIDENCE")) == true else {
            throw PersistenceError.invalid("Preference fixture artifacts are inconsistent")
        }
        self.status = status
        self.model = model
        self.report = report
    }

    private static func decodeArtifact(_ value: JSONValue?, role: String) throws -> Data {
        guard let value, value["role"] == .string(role), value["media_type"] == .string("application/json"),
              let utf8 = value["utf8"]?.stringValue else {
            throw PersistenceError.invalid("Preference artifact is missing or has an unexpected role")
        }
        let bytes = Data(utf8.utf8)
        guard !bytes.isEmpty, bytes.count <= 6 * 1024 * 1024,
              value["byte_length"] == .string(String(bytes.count)),
              value["sha256"] == .string(ContentDigest.sha256(bytes)) else {
            throw PersistenceError.corrupt("Preference artifact length or digest failed verification")
        }
        return bytes
    }
}
