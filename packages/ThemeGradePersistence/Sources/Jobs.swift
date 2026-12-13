import Foundation
import ThemeGradeContracts

extension ProjectCoordinator {
    private static let jobMethods: Set<String> = [
        "analysis.probe", "analysis.shots", "analysis.describe", "analysis.retrieve", "analysis.shot_histograms", "reference.fit", "planner.propose",
        "mask.track", "preference.train", "preference.rank", "quality.evaluate", "export"
    ]

    public func beginJob(projectID: UUID?, expectedRevision: Int64?, method: String, input: Data) throws -> JobTicket {
        try createJob(projectID: projectID, expectedRevision: expectedRevision, method: method, input: input, start: true)
    }

    public func enqueueJob(projectID: UUID?, expectedRevision: Int64?, method: String, input: Data) throws -> JobTicket {
        try createJob(projectID: projectID, expectedRevision: expectedRevision, method: method, input: input, start: false)
    }

    func createJob(projectID: UUID?, expectedRevision: Int64?, method: String, input: Data, start: Bool,
                   reserve: ((JobTicket) throws -> Void)? = nil) throws -> JobTicket {
        guard Self.jobMethods.contains(method), input.count <= 8 * 1024 * 1024 else {
            throw PersistenceError.invalid("Unsupported job method or oversized job input")
        }
        return try locked {
            try db.transaction {
                let now = Self.timestamp()
                try validateJobRevision(projectID: projectID, revision: expectedRevision)
                try requireJobLane(method: method)
                let id = Self.newID()
                let attempt = Self.newID()
                let payload = try register(input, mediaType: "application/octet-stream", role: "job_payload", at: now)
                let manifest = try registerJSON([
                    "schema_version": "1.0.0", "job_id": .uuid(id), "attempt_id": .uuid(attempt), "method": .string(method),
                    "project_id": .uuid(projectID), "project_revision": .text(expectedRevision.map(String.init)),
                    "payload_sha256": .string(payload)
                ] as [String: WireValue], role: "job_input", at: now)
                try edge(manifest, payload, role: "job_payload")
                let state: JobState = start ? .running : .queued
                try db.execute("""
                    INSERT INTO jobs(id,project_id,method,state,latest_attempt_id,input_sha256,created_at,updated_at)
                    VALUES(?,?,?,?,?,?,?,?)
                    """, [.uuid(id), .uuid(projectID), .text(method), .text(state.rawValue), .uuid(attempt),
                          .text(manifest), .text(now), .text(now)])
                try insertAttempt(attempt, jobID: id, number: 1, start: start, at: now)
                let ticket = JobTicket(jobID: id, attemptID: attempt, projectID: projectID,
                                       projectRevision: expectedRevision, method: method)
                try maintenance.claim(ticket, in: db)
                try reserve?(ticket)
                return ticket
            }
        }
    }

    private func requireJobLane(method: String) throws {
        let comparator = JobLane(method: method) == .export ? "=" : "<>"
        let running = try required("""
            SELECT COUNT(*) AS active FROM jobs WHERE state IN ('queued','running','cancel_requested') AND method \(comparator) 'export'
            """, label: "Active jobs").int("active")
        guard running == 0 else { throw PersistenceError.conflict("A job with this execution profile is already active") }
    }

    private func insertAttempt(_ id: UUID, jobID: UUID, number: Int64, start: Bool, at time: String) throws {
        let state: JobState = start ? .running : .queued
        try db.execute("""
            INSERT INTO job_attempts(id,job_id,attempt_number,state,started_at) VALUES(?,?,?,?,?)
            """, [.uuid(id), .uuid(jobID), .int(number), .text(state.rawValue), start ? .text(time) : .null])
        try appendJobEvent(jobID: jobID, event: "queued", state: .queued, now: time)
        if start { try appendJobEvent(jobID: jobID, event: "running", state: .running, now: time) }
    }

    public func startJob(_ ticket: JobTicket) throws -> JobState {
        try locked {
            try db.transaction {
                let live = try jobState(ticket)
                if live != .queued { return live }
                let now = Self.timestamp()
                if ticket.method != "export", let projectID = ticket.projectID,
                   try project(id: projectID).revision != ticket.projectRevision {
                    try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .cancelled, now: now)
                    return .cancelled
                }
                try db.execute("UPDATE job_attempts SET started_at=? WHERE id=? AND job_id=?",
                               [.text(now), .uuid(ticket.attemptID), .uuid(ticket.jobID)])
                try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .running, now: now)
                return .running
            }
        }
    }

    public func retryJob(_ ticket: JobTicket) throws -> JobTicket {
        try locked {
            try db.transaction {
                let row = try job(ticket)
                let previous = try jobState(ticket)
                guard row["latest_attempt_id"].id == ticket.attemptID,
                      previous.terminal, previous != .succeeded else {
                    throw PersistenceError.conflict("Only the latest unsuccessful terminal attempt can be retried")
                }
                if ticket.method != "export" {
                    try validateJobRevision(projectID: ticket.projectID, revision: ticket.projectRevision)
                } else if let owner = ticket.projectID {
                    _ = try project(id: owner)
                }
                try requireJobLane(method: ticket.method)
                let number = try row.int("attempt_number").addingReportingOverflow(1)
                guard !number.overflow else { throw PersistenceError.invalid("Job attempt exceeds Int64") }
                let now = Self.timestamp()
                let attempt = Self.newID()
                try insertAttempt(attempt, jobID: ticket.jobID, number: number.partialValue, start: true, at: now)
                try db.execute("""
                    UPDATE jobs SET state='running',latest_attempt_id=?,output_sha256=NULL,cancel_requested=0,updated_at=?
                    WHERE id=? AND latest_attempt_id=?
                    """, [.uuid(attempt), .text(now), .uuid(ticket.jobID), .uuid(ticket.attemptID)])
                let next = JobTicket(jobID: ticket.jobID, attemptID: attempt, projectID: ticket.projectID,
                                     projectRevision: ticket.projectRevision, method: ticket.method)
                try maintenance.claim(next, in: db)
                return next
            }
        }
    }

    public func jobInput(_ ticket: JobTicket) throws -> Data {
        try locked {
            let row = try job(ticket)
            guard let digest = try jsonArtifact(row.text("input_sha256")).objectValue?["payload_sha256"]?.stringValue else {
                throw PersistenceError.corrupt("Job snapshot payload is missing")
            }
            return try artifact(digest: digest)
        }
    }

    public func jobOutput(_ ticket: JobTicket) throws -> Data? {
        try locked {
            guard let digest = try job(ticket)["attempt_output_sha256"].string else { return nil }
            return try artifact(digest: digest)
        }
    }

    private func validateJobRevision(projectID: UUID?, revision: Int64?) throws {
        if let projectID {
            let live = try project(id: projectID).revision
            guard let revision else { throw PersistenceError.invalid("Project jobs must declare a revision") }
            guard revision == live else { throw PersistenceError.stale(expected: revision, actual: live) }
        } else if revision != nil {
            throw PersistenceError.invalid("Project revision requires a project")
        }
    }

    private func job(_ ticket: JobTicket) throws -> SQLRow {
        let row = try required("""
            SELECT j.*,a.state AS attempt_state,a.attempt_number,a.output_sha256 AS attempt_output_sha256
            FROM jobs j JOIN job_attempts a ON a.job_id=j.id WHERE j.id=? AND a.id=?
            """, [.uuid(ticket.jobID), .uuid(ticket.attemptID)], label: "Job attempt")
        let context = try jsonArtifact(row.text("input_sha256")).objectValue
        guard row["project_id"].id == ticket.projectID, row["method"].string == ticket.method,
              context?["project_revision"]?.stringValue == ticket.projectRevision.map(String.init) else {
            throw PersistenceError.invalid("Invalid job ticket context")
        }
        return row
    }

    public func jobState(_ ticket: JobTicket) throws -> JobState {
        try locked {
            guard let state = try JobState(rawValue: job(ticket).text("attempt_state")) else {
                throw PersistenceError.corrupt("Unknown job state")
            }
            return state
        }
    }

    /// Reading a ticket is shared. Only its coordinator or startup recovery can mutate an active attempt.
    func requireJobAuthority(_ ticket: JobTicket) throws {
        try requireJobAuthority(jobID: ticket.jobID, attemptID: ticket.attemptID)
    }

    private func requireJobAuthority(jobID: UUID, attemptID: UUID) throws {
        guard !maintenance.owns(attemptID) else { return }
        let row = try required("""
            SELECT j.method, a.state FROM job_attempts a JOIN jobs j ON j.id = a.job_id
            WHERE a.id = ? AND a.job_id = ?
            """, [.uuid(attemptID), .uuid(jobID)], label: "Job attempt")
        guard let current = JobState(rawValue: try row.text("state")) else {
            throw PersistenceError.corrupt("Unknown job state")
        }
        if !current.terminal, !recoveringLanes.contains(JobLane(method: try row.text("method"))) {
            throw PersistenceError.conflict("Only the coordinator that started the job can change this attempt")
        }
    }

    public func cancelJob(_ ticket: JobTicket) throws -> JobState {
        try locked {
            try db.transaction {
                let live = try jobState(ticket)
                if live.terminal || live == .cancelRequested { return live }
                let next: JobState = live == .queued ? .cancelled : .cancelRequested
                try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: next, now: Self.timestamp())
                return next
            }
        }
    }

    public func finishJob(_ ticket: JobTicket, output: Data? = nil, error: String? = nil) throws -> JobState {
        guard !(output != nil && error != nil), (output?.count ?? 0) <= 8 * 1024 * 1024 else {
            throw PersistenceError.invalid("Job completion has conflicting or oversized results")
        }
        return try locked {
            try db.transaction {
                let live = try jobState(ticket)
                if live.terminal { return live }
                // A rejected completion must not install an output or error blob before rollback.
                try requireJobAuthority(ticket)
                guard live == .running || live == .cancelRequested else {
                    throw PersistenceError.conflict("Job attempt is not running")
                }
                let now = Self.timestamp()
                let state: JobState
                if live == .cancelRequested {
                    state = .cancelled
                } else if ticket.method != "export", let projectID = ticket.projectID,
                          try project(id: projectID).revision != ticket.projectRevision {
                    state = .stale
                } else {
                    state = error == nil ? .succeeded : .failed
                }
                // Reserved jobs can succeed only through their publication and recovery paths.
                if state == .succeeded, ticket.method == "export",
                   try !db.query("""
                      SELECT 1 FROM native_export_reservations WHERE job_id=?
                      UNION ALL SELECT 1 FROM fcpxml_return_publications WHERE job_id=? LIMIT 1
                      """, [.uuid(ticket.jobID), .uuid(ticket.jobID)]).isEmpty {
                    throw PersistenceError.conflict("A reserved export requires verified publication")
                }
                let result = state == .succeeded
                    ? try output.map { try register($0, mediaType: "application/octet-stream", role: "job_output", at: now) }
                    : nil
                let detail = state == .failed ? try registerJSON([
                    "schema_version": "1.0.0", "detail": .string(String((error ?? "Job failed").prefix(512)))
                ] as [String: WireValue], role: "job_error", at: now) : nil
                try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: state, now: now,
                              output: result, error: detail)
                return state
            }
        }
    }

    func appendJobEvent(jobID: UUID, event: String, state: JobState, now: String) throws {
        let sequence = try required("SELECT COALESCE(MAX(sequence_number),0)+1 AS next FROM job_events WHERE job_id=?",
                                    [.uuid(jobID)], label: "Job event sequence").int("next")
        let payload = try registerJSON(["schema_version": "1.0.0", "state": .string(state.rawValue)] as [String: WireValue],
                                       role: "job_event", at: now)
        try db.execute("""
            INSERT INTO job_events(id,job_id,sequence_number,event_type,payload_sha256,created_at) VALUES(?,?,?,?,?,?)
            """, [.uuid(Self.newID()), .uuid(jobID), .int(sequence), .text(event), .text(payload), .text(now)])
    }

    func updateJob(jobID: UUID, attemptID: UUID, state: JobState, now: String, output: String? = nil, error: String? = nil) throws {
        try requireJobAuthority(jobID: jobID, attemptID: attemptID)
        try db.execute("""
            UPDATE job_attempts SET state=?,output_sha256=?,error_sha256=?,finished_at=? WHERE id=? AND job_id=?
            """, [.text(state.rawValue), output.map(SQLValue.text) ?? .null, error.map(SQLValue.text) ?? .null,
                  state.terminal ? .text(now) : .null, .uuid(attemptID), .uuid(jobID)])
        try db.execute("""
            UPDATE jobs SET state=?,output_sha256=?,cancel_requested=?,updated_at=? WHERE id=? AND latest_attempt_id=?
            """, [.text(state.rawValue), output.map(SQLValue.text) ?? .null, .int(state == .cancelRequested ? 1 : 0),
                  .text(now), .uuid(jobID), .uuid(attemptID)])
        try appendJobEvent(jobID: jobID, event: state.rawValue, state: state, now: now)
        if state.terminal { maintenance.release(attemptID, in: db) }
    }

    func recoverInterruptedJobs(excluding live: Set<JobLane>) throws {
        try locked {
            try db.transaction {
                let now = Self.timestamp()
                for row in try db.query("SELECT id,latest_attempt_id,method FROM jobs WHERE state IN ('queued','running','cancel_requested')") {
                    if try live.contains(JobLane(method: row.text("method"))) { continue }
                    try updateJob(jobID: row.id("id"), attemptID: row.id("latest_attempt_id"), state: .interrupted, now: now)
                }
            }
        }
    }
}
