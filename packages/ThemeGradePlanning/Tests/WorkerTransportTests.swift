import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradePlanning

final class WorkerTransportTests: XCTestCase {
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
