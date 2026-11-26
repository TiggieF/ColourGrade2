import Foundation
import XCTest
import ThemeGradeMedia

final class StillMediaTests: XCTestCase {
    func testTaggedPNGUnassociatesColourAndClearsTransparentRGB() throws {
        let decoded = try StillMedia.open(transparentPNG())
        XCTAssertEqual(decoded.width, 2)
        XCTAssertEqual(decoded.height, 1)
        XCTAssertFalse(decoded.profileWasDeclared)
        XCTAssertEqual(decoded.rgba.count, 8)
        for (actual, numerator) in zip(decoded.rgba.prefix(3), [192.0, 96.0, 48.0]) {
            XCTAssertEqual(Double(actual), numerator / 255, accuracy: 3e-5)
        }
        XCTAssertEqual(decoded.rgba[3], Float(128) / 255)
        XCTAssertEqual(Array(decoded.rgba.suffix(4)), [0, 0, 0, 0])
    }

    func testStillPublicationRefusesSourceAndExistingAliasesInBothFileModes() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appending(path: "source.png")
        let hardLink = folder.appending(path: "hard-link.png")
        let symlink = folder.appending(path: "sym-link.png")
        let original = try transparentPNG()
        try original.write(to: source)
        try manager.linkItem(at: source, to: hardLink)
        try manager.createSymbolicLink(at: symlink, withDestinationURL: source)
        let graded = try StillMedia.encode([0.125, 0.25, 0.5, 1], width: 1, height: 1, preset: .png)

        for permissions in [0o444, 0o644] {
            try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: source.path)
            for destination in [source, hardLink, symlink] {
                XCTAssertThrowsError(try StillMedia.publish(graded, to: destination)) {
                    guard case StillMediaError.exportFailed = $0 else { return XCTFail("Unexpected error: \($0)") }
                }
                XCTAssertEqual(try Data(contentsOf: destination), original)
            }
        }
        let export = folder.appending(path: "graded.png")
        try StillMedia.publish(graded, to: export)
        XCTAssertEqual(try Data(contentsOf: export), graded)
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: folder.path)),
                       [source.lastPathComponent, hardLink.lastPathComponent, symlink.lastPathComponent, export.lastPathComponent])
    }

    private func transparentPNG() throws -> Data {
        // 2 × 1, tagged sRGB; raw unassociated RGBA8 is (192,96,48,128), (255,64,32,0).
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAAXNSR0IArs4c6QAAABFJREFUeJxjOJBg0PDfQYEBABFFAzBevMOlAAAAAElFTkSuQmCC"))
    }
}
