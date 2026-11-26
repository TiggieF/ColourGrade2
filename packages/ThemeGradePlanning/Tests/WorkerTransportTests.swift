import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradePlanning

final class WorkerTransportTests: XCTestCase {
    @MainActor
    func testSubmittedCancellationWaitsForAcknowledgementAcrossFragmentedReply() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let python = root.appending(path: "Python/bin/python3.11")
        try FileManager.default.createDirectory(at: python.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let script = #"""
        #!/usr/bin/python3
        import json
        import pathlib
        import sys
        import time

        source = sys.stdin.buffer
        output = sys.stdout.buffer
        root = pathlib.Path(__file__).parents[2]

        def receive():
            size = int(source.readline().split(b":")[1])
            assert source.readline() == b"\r\n"
            return json.loads(source.read(size))

        def reply(identifier, result):
            body = json.dumps({"jsonrpc": "2.0", "id": identifier, "result": result}).encode()
            return f"Content-Length: {len(body)}\r\n\r\n".encode() + body

        hello = receive()
        output.write(reply(hello["id"], {
            "protocol_version": "1.0.0", "schema_version": "1.0.0",
            "supported_schema_versions": ["1.0.0"], "operation_version": "tg-color-1",
            "adapter_capabilities": {"methods": ["analysis.describe"]},
        }))
        output.flush()
        computation = receive()
        late_result = reply(computation["id"], {"unexpected_result": True})
        output.write(late_result[:late_result.index(b"{") + 1])
        output.flush()
        (root / "submitted").touch()

        cancel = receive()
        assert cancel["method"] == "worker.cancel"
        assert cancel["params"]["attempt_id"] == computation["params"]["scope"]["attempt_id"]
        time.sleep(0.15)
        (root / "acknowledged").touch()
        output.write(late_result[late_result.index(b"{") + 1:] + reply(cancel["id"], {
            "schema_version": "1.0.0", "acknowledged": True, "already_terminal": True,
        }))
        output.flush()
        """#
        try Data(script.utf8).write(to: python)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: python.path)

        let worker = WorkerClient(root: root.appending(path: "Staging"), resources: root)
        let id = UUIDv7.make()
        let scope = WorkerScope(projectID: id, revision: 1, sourceAssetID: id,
            sourceDigest: String(repeating: "0", count: 64), clipInstanceID: id,
            mappingID: id, gradeID: id, themeID: id, themeVersionID: id)
        let task = Task.detached {
            var acknowledged = false
            do {
                _ = try worker.run(method: "analysis.describe", scope: scope, payload: .null) { event in
                    if case .cancellationAcknowledged(alreadyTerminal: true) = event { acknowledged = true }
                }
                return false
            } catch is CancellationError {
                return acknowledged
            }
        }
        let submitted = root.appending(path: "submitted").path
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while !FileManager.default.fileExists(atPath: submitted) && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let didSubmit = FileManager.default.fileExists(atPath: submitted)
        task.cancel()
        let acknowledged = try await task.value
        XCTAssertTrue(didSubmit)
        XCTAssertTrue(acknowledged, "Cancellation should consume the matching acknowledgement and discard the late reply.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "acknowledged").path))
    }

    func testMissingBundledHostFailsBeforeCreatingAnAttempt() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let worker = WorkerClient(root: root, appBundle: .main)
        let id = UUIDv7.make()
        let scope = WorkerScope(projectID: id, revision: 1, sourceAssetID: id,
            sourceDigest: String(repeating: "0", count: 64), clipInstanceID: id,
            mappingID: id, gradeID: id, themeID: id, themeVersionID: id)
        XCTAssertThrowsError(try worker.run(method: "analysis.describe", scope: scope, payload: .null)) { error in
            guard case WorkerError.unavailable = error else { return XCTFail("Expected unavailable, got \(error).") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testBlockedRequestWriteHonorsDeadline() throws {
        let requests = Pipe()
        let responses = Pipe()
        var transport = try RPCTransport(writer: requests.fileHandleForWriting, reader: responses.fileHandleForReading)
        let payload = JSONValue.string(String(repeating: "x", count: 512 * 1024))
        XCTAssertThrowsError(try transport.call("analysis.fixture", params: payload, timeout: 0.2)) { error in
            guard case WorkerError.timeout = error else { return XCTFail("Expected a write deadline, got \(error).") }
        }
    }

    func testClosedRequestPipeReturnsAnError() throws {
        let requests = Pipe()
        let responses = Pipe()
        var transport = try RPCTransport(writer: requests.fileHandleForWriting, reader: responses.fileHandleForReading)
        try requests.fileHandleForReading.close()
        XCTAssertThrowsError(try transport.call("analysis.fixture", params: .null, timeout: 0.2)) { error in
            guard case WorkerError.protocolFailure = error else { return XCTFail("Expected a pipe failure, got \(error).") }
        }
    }

    func testMalformedReplyIsReportedAsAWorkerProtocolFailure() throws {
        let requests = Pipe()
        let responses = Pipe()
        try responses.fileHandleForWriting.write(contentsOf: Data("Content-Length: 1\r\n\r\n{".utf8))
        var transport = try RPCTransport(writer: requests.fileHandleForWriting, reader: responses.fileHandleForReading)
        XCTAssertThrowsError(try transport.call("analysis.fixture", params: .null, timeout: 0.2)) { error in
            guard case WorkerError.protocolFailure = error else { return XCTFail("Expected a protocol failure, got \(error).") }
        }
    }

    func testInvalidLengthHeadersAndTruncatedReplyFailWithinTheCallDeadline() throws {
        let cases = [
            "duplicate length": "Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}",
            "oversized header": String(repeating: "x", count: 8193) + "\r\n\r\n",
            "oversized body": "Content-Length: 8388609\r\n\r\n",
            "EOF mid-body": "Content-Length: 3\r\n\r\n{}"
        ]
        for (label, frame) in cases {
            let requests = Pipe()
            let responses = Pipe()
            try responses.fileHandleForWriting.write(contentsOf: Data(frame.utf8))
            try responses.fileHandleForWriting.close()
            var transport = try RPCTransport(writer: requests.fileHandleForWriting,
                                             reader: responses.fileHandleForReading)
            XCTAssertThrowsError(try transport.call("analysis.fixture", params: .null, timeout: 0.5), label) { error in
                guard case WorkerError.protocolFailure = error else {
                    return XCTFail("\(label) expected a protocol failure, got \(error).")
                }
            }
        }
    }

    func testMaximumLengthHeaderWaitsForTheRestOfItsFragmentedSeparator() throws {
        let requests = Pipe()
        let responses = Pipe()
        let field = "Content-Length:2"
        let partialFrame = "Content-Length:" + String(repeating: " ", count: 8_192 - field.utf8.count) + "2\r"
        try responses.fileHandleForWriting.write(contentsOf: Data(partialFrame.utf8))
        var transport = try RPCTransport(writer: requests.fileHandleForWriting, reader: responses.fileHandleForReading)
        XCTAssertThrowsError(try transport.call("analysis.fixture", params: .null, timeout: 0.2)) { error in
            guard case WorkerError.timeout = error else {
                return XCTFail("Expected to wait for the remaining separator bytes, got \(error).")
            }
        }
    }

    @MainActor
    func testCancelledWriteReturnsWhileWorkerIsUnresponsive() async throws {
        let requests = Pipe()
        let responses = Pipe()
        let task = Task.detached {
            let payload = JSONValue.string(String(repeating: "x", count: 512 * 1024))
            var transport = try RPCTransport(writer: requests.fileHandleForWriting, reader: responses.fileHandleForReading)
            return try transport.call("analysis.fixture", params: payload, timeout: 2)
        }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A cancelled request unexpectedly completed.")
        } catch is CancellationError {}
    }
}
