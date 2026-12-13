import Foundation
import ThemeGradeContracts
import ThemeGradePlanning
import ThemeGradeWorkflows
@testable import ThemeGradePersistence
import XCTest

final class RankerEvaluationTests: XCTestCase {
    func testInactiveEvaluationIsDurableAndCannotChangeThemeHeadOrProjectPin() throws {
        try withLibrary { root, coordinator in
            let theme = try coordinator.createTheme(name: "Still preferences")
            let version = try XCTUnwrap(theme.currentVersionID)
            let project = try coordinator.createProject(name: "Existing pin", themeID: theme.id)
            let pending = try coordinator.beginRankerFixtureEvaluation(
                themeID: theme.id, expectedVersionID: version, manifest: Data("{}".utf8),
                trainingGroups: [], validationGroups: [])
            let simulatedWorkerResult = try result(pending, status: "insufficient_evidence")
            let completed = try coordinator.completeRankerFixtureEvaluation(pending, result: simulatedWorkerResult)
            XCTAssertEqual(completed.state, .succeeded)
            let record = try XCTUnwrap(completed.record)
            XCTAssertEqual(record.status, .insufficientEvidence)
            XCTAssertEqual(record.trainingThemeVersionID, version)
            XCTAssertEqual(try coordinator.completeRankerFixtureEvaluation(pending, result: simulatedWorkerResult).record, record)

            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.rankerEvaluations(themeID: theme.id), [record])
            XCTAssertEqual(try reopened.project(id: project.id), project)
            XCTAssertEqual(try reopened.theme(id: theme.id).currentVersionID, version)
            XCTAssertFalse(try reopened.artifact(digest: record.reportDigest).isEmpty)
            try reopened.verifyIntegrity()
        }
    }

    func testNativeEvaluationUsesTheLocalPythonWorker() throws {
        guard let path = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_RANKER_RESOURCES"] else {
            throw XCTSkip("Set THEMEGRADE_TEST_RANKER_RESOURCES to the bundled worker resource directory")
        }
        try withLibrary { root, coordinator in
            let theme = try coordinator.createTheme(name: "Offline worker")
            let version = try XCTUnwrap(theme.currentVersionID)
            let manifest = try CanonicalJSON.encode(JSONValue.object([
                "schema_version": .string("1.0.0"), "theme_id": .uuid(theme.id), "theme_version_id": .uuid(version),
                "rows": .array([]), "exclusions": .array([]), "rejections": .array([]),
                "provenance": .string("direct_feature_fixture")
            ]))
            let worker = WorkerClient(root: root.appendingPathComponent("worker-staging"),
                                      resources: URL(fileURLWithPath: path))
            let completion = try AnalysisWorkflow(state: coordinator, worker: worker).evaluateRankerFixture(
                themeID: theme.id, expectedVersionID: version, manifest: manifest,
                trainingGroups: [], validationGroups: [])
            let record = try XCTUnwrap(completion.record)
            let report = try CanonicalJSON.decode(JSONValue.self, from: coordinator.artifact(digest: record.reportDigest))
            XCTAssertEqual(completion.state, .succeeded)
            XCTAssertEqual(record.status, .insufficientEvidence)
            XCTAssertEqual(report["activation_eligible"], .bool(false))
            XCTAssertEqual(report["failures"], .array([.string("INSUFFICIENT_EVIDENCE"),
                .string("PROTECTED_FIXTURES_MISSING"), .string("SYNTHETIC_EVIDENCE")]))
        }
    }

    func testUnavailableWorkerReleasesLaneAndCancelledAttemptCannotEnterRegistry() throws {
        try withLibrary { root, coordinator in
            let theme = try coordinator.createTheme(name: "Cancellation")
            let version = try XCTUnwrap(theme.currentVersionID)
            let manifest = Data("{}".utf8)
            let worker = WorkerClient(root: root.appending(path: "staging"), resources: root.appending(path: "Missing"))
            XCTAssertThrowsError(try AnalysisWorkflow(state: coordinator, worker: worker).evaluateRankerFixture(
                themeID: theme.id, expectedVersionID: version, manifest: manifest, trainingGroups: [], validationGroups: []
            )) { error in
                guard case WorkerError.unavailable = error else { return XCTFail("Unexpected error: \(error)") }
            }
            let pending = try coordinator.beginRankerFixtureEvaluation(themeID: theme.id,
                expectedVersionID: version, manifest: manifest, trainingGroups: [], validationGroups: [])
            XCTAssertEqual(try coordinator.cancelJob(pending.ticket), .cancelRequested)
            let completion = try coordinator.completeRankerFixtureEvaluation(
                pending, result: result(pending, status: "rejected"))
            XCTAssertEqual(completion.state, .cancelled)
            XCTAssertNil(completion.record)
            XCTAssertTrue(try coordinator.rankerEvaluations(themeID: theme.id).isEmpty)
            XCTAssertEqual(try coordinator.theme(id: theme.id).currentVersionID, version)
            try coordinator.verifyIntegrity()
        }
    }

    func testStaleCompletionAndClaimOfActivationCannotEnterRegistry() throws {
        try withLibrary { _, coordinator in
            let theme = try coordinator.createTheme(name: "Theme owner")
            let version = try XCTUnwrap(theme.currentVersionID)
            let pending = try coordinator.beginRankerFixtureEvaluation(
                themeID: theme.id, expectedVersionID: version, manifest: Data("{}".utf8),
                trainingGroups: [], validationGroups: [])
            XCTAssertThrowsError(try coordinator.completeRankerFixtureEvaluation(
                pending, result: result(pending, status: "validated")))
            let changed = try coordinator.confirmThemeRule(themeID: theme.id, expectedVersionID: version,
                rule: ThemeRuleInput(target: "palette", preference: "Neutral tones"))
            let completed = try coordinator.completeRankerFixtureEvaluation(
                pending, result: result(pending, status: "rejected"))
            XCTAssertEqual(completed.state, .stale)
            XCTAssertNil(completed.record)
            XCTAssertEqual(try coordinator.rankerEvaluations(themeID: theme.id), [])
            XCTAssertEqual(try coordinator.theme(id: theme.id).currentVersionID, changed.themeVersionID)
        }
    }

    private func withLibrary(_ body: (URL, ProjectCoordinator) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root, ProjectCoordinator(root: root))
    }

    private func result(_ pending: PendingRankerFixtureEvaluation, status: String) throws -> JSONValue {
        let evidenceDigest = String(repeating: "a", count: 64)
        let identity: [String: JSONValue] = [
            "schema_version": .string("1.0.0"), "theme_id": .uuid(pending.themeID),
            "training_theme_version_id": .uuid(pending.versionID), "evidence_sha256": .string(evidenceDigest)
        ]
        let model = try CanonicalJSON.encode(JSONValue.object(identity.merging([
            "algorithm": .string("tg-pref-logistic-1"), "seed": .number(1729), "weights": .null
        ]) { _, new in new }))
        let report = try CanonicalJSON.encode(JSONValue.object(identity.merging([
            "model_sha256": .string(ContentDigest.sha256(model)), "result_status": .string(status),
            "activation_eligible": .bool(status == "validated"), "failures": .array([.string("SYNTHETIC_EVIDENCE")]),
            "evidence_provenance": .string("direct_feature_fixture")
        ]) { _, new in new }))
        func artifact(_ bytes: Data, role: String) -> JSONValue {
            .object(["sha256": .string(ContentDigest.sha256(bytes)), "byte_length": .string(String(bytes.count)),
                     "media_type": .string("application/json"), "role": .string(role),
                     "utf8": .string(String(decoding: bytes, as: UTF8.self))])
        }
        return .object([
            "schema_version": .string("1.0.0"), "job_id": .uuid(pending.ticket.jobID),
            "attempt_id": .uuid(pending.ticket.attemptID), "input_sha256": .string(ContentDigest.sha256(pending.manifest)),
            "result_status": .string(status), "model_artifact": artifact(model, role: "model"),
            "report_artifact": artifact(report, role: "metrics")
        ])
    }
}
