import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import XCTest

final class PortableReferenceTests: XCTestCase {
    func testImportRejectsAReferenceWithoutItsDerivativeDependencyBeforePublishing() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let author = try ProjectCoordinator(root: root.appending(path: "Author"))
        let theme = try author.createTheme(name: "Portable references")
        let project = try author.createProject(name: "Reference selection", themeID: theme.id)
        let image = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX1sAAAAASUVORK5CYII="))
        let url = root.appending(path: "Reference.png")
        try image.write(to: url)
        let asset = StillAssetInput(url: url, width: 1, height: 1, profile: .sRGB)
        _ = try author.importReference(projectID: project.id, expectedRevision: project.revision, asset: asset)
        let reference = ReferenceInput(sourceAssetID: asset.id, imagePNG: image, width: 1, height: 1,
                                       facets: ["contrast"], strength: 0.5)
        _ = try author.setReferenceSelection(projectID: project.id, expectedRevision: project.revision, references: [reference])
        let bundle = root.appending(path: "Portable.themegrade")
        _ = try author.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .linked)
        let good = try ProjectCoordinator(root: root.appending(path: "Good recipient"))
        _ = try good.importBundle(from: bundle)
        XCTAssertEqual(try good.referenceSelection(projectID: project.id), try author.referenceSelection(projectID: project.id))

        let entitiesURL = bundle.appending(path: "entities.json")
        let checksumURL = bundle.appending(path: "checksums.json")
        var entities = try CanonicalJSON.decode([String: JSONValue].self, from: Data(contentsOf: entitiesURL))
        var tables = try object(entities["tables"])
        let originalEdges = try XCTUnwrap(tables["blob_edges"]?.arrayValue)
        let changed = originalEdges.filter { edge in
            edge["role"] != .string("reference_input") || edge["child_sha256"] != .string(ContentDigest.sha256(image))
        }
        XCTAssertEqual(changed.count, originalEdges.count - 1)
        tables["blob_edges"] = .array(changed)
        entities["tables"] = .object(tables)
        let rewritten = try CanonicalJSON.encode(JSONValue.object(entities))
        try rewritten.write(to: entitiesURL)
        var checksums = try CanonicalJSON.decode([String: JSONValue].self, from: Data(contentsOf: checksumURL))
        var names = try object(checksums["files"])
        names["entities.json"] = .string(ContentDigest.sha256(rewritten))
        checksums["files"] = .object(names)
        try CanonicalJSON.encode(JSONValue.object(checksums)).write(to: checksumURL)

        let recipient = try ProjectCoordinator(root: root.appending(path: "Invalid recipient"))
        XCTAssertThrowsError(try recipient.importBundle(from: bundle))
        XCTAssertTrue(try recipient.projects().isEmpty)
        try recipient.verifyIntegrity()
    }

    private func object(_ value: JSONValue?) throws -> [String: JSONValue] {
        guard case let .object(fields)? = value else { throw ContractError.invalid("Missing bundle fixture object") }
        return fields
    }
}
