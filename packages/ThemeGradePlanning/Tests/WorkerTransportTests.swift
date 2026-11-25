import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradePlanning

final class WorkerTransportTests: XCTestCase {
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
