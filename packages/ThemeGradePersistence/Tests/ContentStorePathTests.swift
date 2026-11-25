import Darwin
import Foundation
@testable import ThemeGradePersistence
import XCTest

final class ContentStorePathTests: XCTestCase {
    func testAuthorizedCopyRejectsNestedLinksAndCopiesRegularFiles() throws {
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let input = temporary.appending(path: "Input", directoryHint: .isDirectory)
        let outside = temporary.appending(path: "Other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let original = try ContentStore(root: outside)
        let received = try ContentStore(root: temporary.appending(path: "Received", directoryHint: .isDirectory))
        let data = Data("immutable fixture".utf8)
        let digest = try original.put(data)
        let path = "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)"
        let objects = input.appending(path: "objects", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: objects, withDestinationURL: outside.appending(path: "objects"))

        let directory = try ContentStore.openAuthorizedDirectory(input)
        defer { close(directory) }
        XCTAssertThrowsError(try received.copyAuthorizedFile(directory: directory, relativePath: path,
                                                             digest: digest, length: Int64(data.count)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try received.objectURL(digest).path))

        try FileManager.default.removeItem(at: objects)
        let authorized = try ContentStore(root: input)
        XCTAssertEqual(try authorized.put(data), digest)
        try received.copyAuthorizedFile(directory: directory, relativePath: path,
                                        digest: digest, length: Int64(data.count))
        XCTAssertEqual(try received.get(digest, maxBytes: Int64(data.count)), data)
    }
}
