import Darwin
import Foundation
import ThemeGradeContracts
@testable import ThemeGradePersistence
import XCTest

final class LibraryOwnershipTests: XCTestCase {
    private let childKey = "THEMEGRADE_TEST_WRITER_UUID"
    private let sentinel = Data("first frame".utf8)

    private struct RunningWriter: Codable {
        let pid: Int32
        let export: JobTicket
        let analysis: JobTicket
        let snapshot: Data
        let stagedFile: URL
    }

    private func scratch(_ id: UUID = UUID()) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "ThemeGradeOwnership-\(id.uuidString)")
    }

    // The subprocess can only create a fresh library in the test's UUID-named temporary directory.
    private func holdWriter(_ root: URL) throws {
        let files = FileManager.default
        let library = root.appending(path: "Library")
        try files.createDirectory(at: library, withIntermediateDirectories: false)
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Daylight")
        let project = try state.createProject(name: "Export", themeID: theme.id)
        let token = UUIDv7.make()
        let snapshot = try CanonicalJSON.encode([
            "schema_version": "1.0.0", "destination_token": token.uuidString.lowercased(),
            "project_id": project.id.uuidString.lowercased(), "project_revision": String(project.revision),
            "output_preset_id": "master_prores422hq_709"
        ])
        let export = try state.beginVideoExport(projectID: project.id, expectedRevision: project.revision,
            snapshot: snapshot, destination: root.appending(path: "Probe.mov"), destinationToken: token)
        let analysis = try state.beginJob(projectID: project.id, expectedRevision: project.revision,
            method: "analysis.shots", input: Data("{}".utf8))
        let stage = try state.reserveVideoStage(export)
        try sentinel.write(to: stage.output)
        let openFile = try FileHandle(forWritingTo: stage.output)
        defer { try? openFile.close() }
        try openFile.seekToEnd()
        let writer = RunningWriter(pid: getpid(), export: export, analysis: analysis,
                                   snapshot: snapshot, stagedFile: stage.output)
        try JSONEncoder().encode(writer).write(to: root.appending(path: "ready.json"), options: .atomic)
        // Prove that the original open handle still writes to the named file after the second open.
        let deadline = Date().addingTimeInterval(30)
        while !files.fileExists(atPath: root.appending(path: "continue").path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        try openFile.write(contentsOf: sentinel)
        withExtendedLifetime(state) { Thread.sleep(forTimeInterval: 30) }
    }

    func testLiveWriterSurvivesSecondProcessAndCrashRecoversOnce() throws {
        if let raw = ProcessInfo.processInfo.environment[childKey] {
            return try holdWriter(scratch(XCTUnwrap(UUID(uuidString: raw))))
        }
        let id = UUID()
        let root = scratch(id)
        let library = root.appending(path: "Library")
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.arguments = ["xctest", "-XCTest", "ThemeGradePersistenceTests.LibraryOwnershipTests/\(#function.dropLast(2))",
                           Bundle(for: LibraryOwnershipTests.self).bundlePath]
        child.environment = ProcessInfo.processInfo.environment.merging([childKey: id.uuidString]) { _, new in new }
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        func waitForChild(_ condition: () -> Bool) throws {
            let deadline = Date().addingTimeInterval(15)
            while !condition() {
                guard child.isRunning, Date() < deadline else {
                    throw PersistenceError.conflict("Test writer exited early or timed out")
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        let ready = root.appending(path: "ready.json")
        try waitForChild { files.fileExists(atPath: ready.path) }
        let writer = try JSONDecoder().decode(RunningWriter.self, from: Data(contentsOf: ready))
        let projectID = try XCTUnwrap(writer.export.projectID)
        let observer = try ProjectCoordinator(root: library)
        XCTAssertEqual(try observer.jobState(writer.export), .running)
        XCTAssertEqual(try observer.jobState(writer.analysis), .running)
        XCTAssertTrue(try observer.recoverableVideoExports(projectID: projectID).isEmpty)
        XCTAssertThrowsError(try observer.finishJob(writer.analysis, error: "Foreign completion"))
        XCTAssertThrowsError(try observer.discardVideoStage(writer.export))
        XCTAssertEqual(try Data(contentsOf: writer.stagedFile), sentinel)
        try Data().write(to: root.appending(path: "continue"))
        try waitForChild { (try? Data(contentsOf: writer.stagedFile)) == sentinel + sentinel }

        guard child.isRunning, writer.pid == child.processIdentifier, kill(child.processIdentifier, SIGKILL) == 0 else {
            return XCTFail("Could not terminate the test writer")
        }
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
        XCTAssertEqual(child.terminationStatus, SIGKILL)
        let recovered = try ProjectCoordinator(root: library)
        XCTAssertFalse(files.fileExists(atPath: writer.stagedFile.deletingLastPathComponent().path))
        XCTAssertFalse(files.fileExists(atPath: root.appending(path: "Probe.mov").path))
        XCTAssertEqual(try recovered.recoverableVideoExports(projectID: projectID).map(\.ticket), [writer.export])
        let again = try ProjectCoordinator(root: library)
        for ticket in [writer.export, writer.analysis] {
            XCTAssertEqual(try again.jobState(ticket), .interrupted)
            let events = try again.db.query("SELECT id FROM job_events WHERE job_id=? AND event_type='interrupted'",
                                            [.uuid(ticket.jobID)])
            XCTAssertEqual(events.count, 1)
        }
        let next = try recovered.retryVideoExport(writer.export)
        XCTAssertEqual(next.jobID, writer.export.jobID)
        XCTAssertNotEqual(next.attemptID, writer.export.attemptID)
        XCTAssertEqual(try recovered.jobInput(next), writer.snapshot)
        XCTAssertEqual(try observer.jobState(writer.export), .interrupted)
        XCTAssertEqual(try observer.finishJob(writer.export, error: "Late failure"), .interrupted)
        let duringRetry = try ProjectCoordinator(root: library)
        XCTAssertEqual(try duringRetry.jobState(next), .running)
        try recovered.failVideoExport(next, reason: "Test finished")
    }

    func testIndependentLanesAndForeignMutations() throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = try ProjectCoordinator(root: root)
        let queued = try owner.enqueueJob(projectID: nil, expectedRevision: nil, method: "analysis.probe", input: Data())
        var wroteBlob = false
        let observer = try ProjectCoordinator(root: root) { point in
            if point == .installedBlob { wroteBlob = true }
        }
        XCTAssertEqual(try observer.jobState(queued), .queued)
        XCTAssertThrowsError(try observer.cancelJob(queued))
        XCTAssertThrowsError(try observer.startJob(queued))
        XCTAssertEqual(try owner.startJob(queued), .running)
        XCTAssertThrowsError(try observer.finishJob(queued, output: Data("Foreign output".utf8)))
        XCTAssertThrowsError(try observer.finishJob(queued, error: "Foreign error"))
        XCTAssertFalse(wroteBlob)
        XCTAssertThrowsError(try observer.finishJob(queued))
        XCTAssertEqual(try owner.cancelJob(queued), .cancelRequested)
        let export = try observer.beginJob(projectID: nil, expectedRevision: nil, method: "export", input: Data())
        _ = consume observer
        let next = try ProjectCoordinator(root: root)
        XCTAssertEqual(try next.jobState(queued), .cancelRequested)
        XCTAssertEqual(try next.jobState(export), .interrupted)
        XCTAssertEqual(try owner.finishJob(queued), .cancelled)
        let retry = try next.retryJob(queued)
        XCTAssertThrowsError(try owner.finishJob(retry))
        XCTAssertEqual(try next.finishJob(retry), .succeeded)
    }

    func testLeaseFollowsCommitAndRollback() throws {
        let root = scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try ProjectCoordinator(root: root)
        XCTAssertThrowsError(try first.createJob(projectID: nil, expectedRevision: nil, method: "export",
            input: Data(), start: true) { _ in throw PersistenceError.diskFull })
        let second = try ProjectCoordinator(root: root)
        let ticket = try second.beginJob(projectID: nil, expectedRevision: nil, method: "export", input: Data())
        XCTAssertThrowsError(try second.locked {
            try second.db.transaction {
                try second.updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .failed,
                                     now: ProjectCoordinator.timestamp())
                throw PersistenceError.diskFull
            }
        })
        let observer = try ProjectCoordinator(root: root)
        XCTAssertEqual(try observer.jobState(ticket), .running)
        XCTAssertEqual(try second.finishJob(ticket), .succeeded)
        let next = try first.beginJob(projectID: nil, expectedRevision: nil, method: "export", input: Data())
        XCTAssertEqual(try first.finishJob(next), .succeeded)
    }
}
