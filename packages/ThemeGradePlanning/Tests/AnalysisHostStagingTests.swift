import Darwin
import Foundation
import XCTest
@testable import ThemeGradePlanning

final class AnalysisHostStagingTests: XCTestCase {
    func testStageCopiesOnlyExpectedBytesFromReadOnlySingleLinkFile() throws {
        try withDirectory { root in
            let source = root.appending(path: "derivative.bin")
            let goodStage = root.appending(path: "staged.bin")
            let rejectedStage = root.appending(path: "rejected.bin")
            let data = Data("bounded derivative".utf8)
            try data.write(to: source)

            let reader = try FileHandle(forReadingFrom: source)
            defer { try? reader.close() }
            try AnalysisHostWire.copy(reader, to: goodStage, bytes: data.count, checkCancellation: false)
            XCTAssertEqual(try Data(contentsOf: goodStage), data)
            assertRejectedCopy(reader, to: rejectedStage, bytes: data.count + 1)

            let writableReader = try FileHandle(forUpdating: source)
            defer { try? writableReader.close() }
            assertRejectedCopy(writableReader, to: rejectedStage, bytes: data.count)

            let directoryFD = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            XCTAssertGreaterThanOrEqual(directoryFD, 0)
            if directoryFD >= 0 {
                let directory = FileHandle(fileDescriptor: directoryFD, closeOnDealloc: true)
                assertRejectedCopy(directory, to: rejectedStage, bytes: data.count)
            }

            let secondLink = root.appending(path: "second-link.bin")
            try FileManager.default.linkItem(at: source, to: secondLink)
            assertRejectedCopy(reader, to: rejectedStage, bytes: data.count)
            XCTAssertFalse(FileManager.default.fileExists(atPath: rejectedStage.path))
            XCTAssertEqual(try Data(contentsOf: secondLink), data)
        }
    }

    func testStageDoesNotReplaceExistingFilesOrFollowDestinationSymlink() throws {
        try withDirectory { root in
            let source = root.appending(path: "derivative.bin")
            let unrelated = root.appending(path: "unrelated.bin")
            let linkedTarget = root.appending(path: "linked-target.bin")
            let data = Data("bounded derivative".utf8)
            let sentinel = Data("unrelated contents".utf8)
            try data.write(to: source)
            try sentinel.write(to: unrelated)
            try FileManager.default.createSymbolicLink(at: linkedTarget, withDestinationURL: unrelated)

            let reader = try FileHandle(forReadingFrom: source)
            defer { try? reader.close() }
            assertRejectedCopy(reader, to: unrelated, bytes: data.count)
            assertRejectedCopy(reader, to: linkedTarget, bytes: data.count)
            XCTAssertEqual(try Data(contentsOf: unrelated), sentinel)
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: linkedTarget.path), unrelated.path)
        }
    }

    private func assertRejectedCopy(_ source: FileHandle, to target: URL, bytes: Int,
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try AnalysisHostWire.copy(source, to: target, bytes: bytes, checkCancellation: false),
                             file: file, line: line) { error in
            guard case WorkerError.protocolFailure = error else {
                return XCTFail("Unexpected staging error: \(error)", file: file, line: line)
            }
        }
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }
}
