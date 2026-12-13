#if THEMEGRADE_VERIFICATION
import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import ThemeGradePlanning

@MainActor
enum AnalysisIPCVerification {
    private enum Scenario: String, CaseIterable {
        case cooperative, hung, crash, recovery

        var fixture: String { self == .recovery ? "contrast_single" : "slow_cancel" }
    }

    static func run() -> Never {
        Task {
            do {
                let arguments = ProcessInfo.processInfo.arguments
                guard arguments.count == 3, Bundle.main.bundleURL.pathExtension == "app" else {
                    throw ContractError.invalid("Run the packaged app with --verify-analysis-ipc and an empty evidence directory.")
                }
                try await verify(root: URL(filePath: arguments[2]))
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Analysis IPC verification failed: \(error.localizedDescription)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Analysis IPC verification run loop exited.")
    }

    private static func verify(root: URL) async throws {
        let files = FileManager.default
        guard try files.contentsOfDirectory(atPath: root.path).isEmpty,
              let sample = Bundle.main.url(forResource: "tagged_srgb_2x2", withExtension: "png", subdirectory: "Fixtures") else {
            throw ContractError.invalid("Expected an empty evidence directory and the packaged sRGB fixture.")
        }
        let library = root.appending(path: "Library")
        let studio = Studio(root: library)
        studio.importStill(sample, declareSRGB: false)
        guard let state = studio.coordinator, let worker = studio.worker, let clip = studio.clip,
              let recipe = studio.recipe, let dimensions = studio.preview, let project = studio.project else {
            throw ContractError.invalid(studio.error ?? "The packaged sRGB still could not be imported.")
        }
        let sourceHash = ContentDigest.sha256(try Data(contentsOf: sample))
        let base = try studio.refreshScope()
        var workerPIDs = Set<Int32>()
        var attempts: [JobTicket] = []
        for scenario in Scenario.allCases {
            let snapshot = JSONValue.object(["fixture": .string(scenario.fixture)])
            let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision,
                                           method: "planner.propose", input: CanonicalJSON.encode(snapshot))
            let scope = WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID,
                projectID: base.projectID, revision: base.revision, sourceAssetID: base.sourceAssetID,
                sourceDigest: base.sourceDigest, clipInstanceID: base.clipInstanceID, mappingID: base.mappingID,
                gradeID: base.gradeID, themeID: base.themeID, themeVersionID: base.themeVersionID)
            let payload = try plannerPayload(scenario.fixture, scope: scope, recipe: recipe,
                                             width: dimensions.width, height: dimensions.height)
            let pid = try await runAttempt(scenario, state: state, ticket: ticket, worker: worker,
                                           scope: scope, payload: payload)
            guard workerPIDs.insert(pid).inserted,
                  try state.project(id: project.id).revision == project.revision,
                  try state.clip(id: clip.id).workingGradeID == clip.workingGradeID,
                  try state.approvedExamples(projectID: project.id).isEmpty else {
                throw ContractError.invalid("Worker recovery reused a process or changed the pinned grade or evidence.")
            }
            attempts.append(ticket)
        }

        let reopened = try ProjectCoordinator(root: library)
        let expected: [JobState] = [.cancelled, .cancelled, .failed, .succeeded]
        guard try attempts.map({ try reopened.jobState($0) }) == expected,
              try reopened.project(id: project.id).revision == project.revision,
              try reopened.clip(id: clip.id).workingGradeID == clip.workingGradeID,
              ContentDigest.sha256(try Data(contentsOf: sample)) == sourceHash else {
            throw ContractError.invalid("Reopen changed worker history, the active grade or the original.")
        }
        studio.edit { $0.exposureEV = 1 }
        studio.commitDraft(label: "Manual grade after IPC failure")
        guard studio.recipe?.globalOps.exposureEV == 1, studio.project?.revision == project.revision + 1,
              studio.clip?.workingGradeID != clip.workingGradeID else {
            throw ContractError.invalid(studio.error ?? "Manual grading failed after worker recovery.")
        }
        print("Reopened worker history and unchanged active grade; manual grade then committed.")
    }

    private static func runAttempt(
        _ scenario: Scenario, state: ProjectCoordinator, ticket: JobTicket, worker: WorkerClient,
        scope: WorkerScope, payload: JSONValue
    ) async throws -> Int32 {
        try await Task { @MainActor in
            let clock = ProcessInfo.processInfo
            var workerPID: Int32 = 0
            var started = false
            var triggered: TimeInterval?
            var acknowledgement: TimeInterval?
            var computationCancelled = false
            do {
                let result = try worker.run(method: "planner.propose", scope: scope, payload: payload) { event in
                    switch event {
                    case let .launched(pid): workerPID = pid
                    case .started:
                        guard !started, workerPID > 0 else {
                            throw ContractError.invalid("Unexpected worker computation sequence.")
                        }
                        started = true
                        if scenario == .recovery { return }
                        if scenario == .crash {
                            triggered = clock.systemUptime
                            guard kill(workerPID, SIGKILL) == 0 else {
                                throw ContractError.invalid("Could not terminate the owned worker for the crash test.")
                            }
                            return
                        }
                        if scenario == .hung, kill(workerPID, SIGSTOP) != 0 {
                            throw ContractError.invalid("Could not suspend the owned worker for the hang test.")
                        }
                        guard try state.cancelJob(ticket) == .cancelRequested else {
                            throw ContractError.invalid("A running analysis attempt did not commit cancellation first.")
                        }
                        triggered = clock.systemUptime
                        withUnsafeCurrentTask { $0?.cancel() }
                    case let .cancellationAcknowledged(alreadyTerminal):
                        if !alreadyTerminal, let triggered { acknowledgement = clock.systemUptime - triggered }
                    case .computationCancelled: computationCancelled = true
                    }
                }
                guard scenario == .recovery, started, result["status"] == .string("proposed"),
                      result["proposal_id"] == payload["proposal_id"],
                      result["candidates"]?.arrayValue?.first?["candidate_id"] == payload["candidate_ids"]?.arrayValue?.first else {
                    throw ContractError.invalid("An interrupted result escaped or recovery returned the wrong proposal.")
                }
                let bytes = try CanonicalJSON.encode(result)
                guard try state.finishJob(ticket, output: bytes) == .succeeded,
                      try state.cancelJob(ticket) == .succeeded,
                      try state.artifact(digest: ContentDigest.sha256(bytes)) == bytes else {
                    throw ContractError.invalid("The completed recovery attempt did not retain its output.")
                }
                print("Recovery completed on worker PID \(workerPID) and terminal cancel retained its output.")
            } catch is CancellationError {
                guard let triggered, try state.finishJob(ticket) == .cancelled else {
                    throw ContractError.invalid("Cancellation did not finish the owned attempt.")
                }
                let elapsed = clock.systemUptime - triggered
                switch scenario {
                case .cooperative:
                    guard let acknowledgement, acknowledgement <= 2, computationCancelled else {
                        throw ContractError.invalid("The computing worker did not acknowledge within 2 seconds and return E_CANCELLED.")
                    }
                    print("Cooperative PID \(workerPID): acknowledgement \(acknowledgement) s, closed \(elapsed) s.")
                case .hung:
                    guard acknowledgement == nil, !computationCancelled, (10...11.5).contains(elapsed) else {
                        throw ContractError.invalid("The unresponsive worker did not reach the cancellation grace deadline (\(elapsed) s).")
                    }
                    print("Hung PID \(workerPID): grace expired and worker closed in \(elapsed) s.")
                default: throw ContractError.invalid("Unexpected cancellation during crash or recovery.")
                }
            } catch WorkerError.protocolFailure {
                guard scenario == .crash, let triggered, try state.finishJob(ticket, error: "Worker crashed.") == .failed else {
                    throw WorkerError.protocolFailure
                }
                print("Crashed PID \(workerPID): transport failed and worker closed in \(clock.systemUptime - triggered) s.")
            }
            guard workerPID > 0, kill(workerPID, 0) == -1, errno == ESRCH else {
                throw ContractError.invalid("The attempt still owns a live worker process.")
            }
            return workerPID
        }.value
    }

    private static func plannerPayload(
        _ fixture: String, scope: WorkerScope, recipe: RecipeV1, width: Int, height: Int
    ) throws -> JSONValue {
        guard case .object(var context) = scope.json else { throw WorkerError.protocolFailure }
        context.removeValue(forKey: "attempt_id")
        let recipeValue = try CanonicalJSON.value(recipe)
        let recipeBytes = try CanonicalJSON.encode(recipeValue)
        let fixtureContext: [String: JSONValue] = [
            "schema_version": .string("1.0.0"), "operation_schema_version": .string("tg-color-1"),
            "base_recipe_sha256": .string(ContentDigest.sha256(recipeBytes)), "current_recipe": recipeValue,
            "user_feedback_id": .uuid(UUIDv7.make()), "instruction_text": .string("Soften the contrast."),
            "requested_scope": .string("shot"), "allowed_targets": .array([]),
            "representative_frames": .array([.object([
                "frame_id": .uuid(UUIDv7.make()), "source_time": .null, "image_sha256": .string(scope.sourceDigest),
                "width": .number(Double(width)), "height": .number(Double(height)),
                "analysis_profile_id": .string(ColorProfile.sRGB.rawValue)
            ])]),
            "reference_selection_version_id": .null, "selected_references": .array([]), "approved_examples": .array([]),
            "confirmed_rules": .array([]), "unresolved_inferences": .array([]),
            "budget": .object(["max_candidates": .number(1), "max_edits": .number(32),
                "max_output_tokens": .number(4096), "deadline_ms": .number(60_000)]),
            "capabilities": .object(["render_limits": .object([
                "max_local_layers_per_recipe": .number(8), "max_appearance_locks_per_recipe": .number(4),
                "max_control_keyframes_in_recipe_closure": .number(10_000),
                "max_distinct_recipe_dependencies": .number(128), "max_baseline_depth": .number(16)
            ])])
        ]
        context.merge(fixtureContext) { _, value in value }
        return .object(["adapter_id": .string("recorded_mock_v1"), "fixture_id": .string(fixture),
            "context": .object(context), "proposal_id": .uuid(UUIDv7.make()),
            "candidate_ids": .array([.uuid(UUIDv7.make())])])
    }
}
#endif
