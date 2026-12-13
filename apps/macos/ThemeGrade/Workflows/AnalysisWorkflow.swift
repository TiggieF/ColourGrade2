import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import ThemeGradePlanning

/// Runs on the caller's analysis task. The coordinator owns the frozen inputs,
/// job lane and final transaction. The workflow owns dispatch and interruption.
package struct AnalysisWorkflow {
    let state: ProjectCoordinator
    let worker: WorkerClient

    package init(state: ProjectCoordinator, worker: WorkerClient) {
        self.state = state
        self.worker = worker
    }

    func run<Result>(_ ticket: JobTicket, failure: String, dispatch: () throws -> Result) throws -> Result {
        do {
            try Task.checkCancellation()
            let live = try state.jobState(ticket)
            if live == .cancelRequested { throw CancellationError() }
            guard live == .running else { throw PersistenceError.conflict("Analysis attempt is no longer running.") }
            return try dispatch()
        } catch is CancellationError {
            _ = try state.cancelJob(ticket)
            _ = try state.finishJob(ticket)
            throw CancellationError()
        } catch {
            _ = try state.finishJob(ticket, error: failure)
            throw error
        }
    }

    /// A fixture may contribute an inactive evaluation only. Dispatch the
    /// coordinator's frozen split and manifest, even if the theme later moves.
    package func evaluateRankerFixture(
        themeID: UUID, expectedVersionID: UUID, manifest: Data,
        trainingGroups: [UUID], validationGroups: [UUID]
    ) throws -> RankerEvaluationCompletion {
        try Task.checkCancellation()
        let pending = try state.beginRankerFixtureEvaluation(themeID: themeID, expectedVersionID: expectedVersionID,
            manifest: manifest, trainingGroups: trainingGroups, validationGroups: validationGroups)
        return try run(pending.ticket, failure: "Preference fixture worker failed") {
            let result = try worker.runPreferenceFixture(
                jobID: pending.ticket.jobID, attemptID: pending.ticket.attemptID,
                themeID: pending.themeID, versionID: pending.versionID, manifest: pending.manifest,
                trainingGroups: pending.trainingGroups, validationGroups: pending.validationGroups)
            try Task.checkCancellation()
            return try state.completeRankerFixtureEvaluation(pending, result: result)
        }
    }
}
