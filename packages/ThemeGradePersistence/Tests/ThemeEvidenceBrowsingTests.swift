import Foundation
import ImageIO
import ThemeGradeContracts
import ThemeGradePersistence
import UniformTypeIdentifiers
import XCTest

final class ThemeEvidenceBrowsingTests: XCTestCase {
    func testPinnedEvidenceShowsSavedSourceAndResultAfterReopeningAndRollback() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Dusk")
        let project = try state.createProject(name: "Coast", themeID: theme.id)
        let png = try makePNG()
        let url = root.appending(path: "Beach.png")
        try png.write(to: url)
        let input = StillAssetInput(url: url, width: 2, height: 2, profile: .sRGB)
        var recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
        _ = try state.importStill(projectID: project.id, expectedRevision: 1, asset: input, recipe: recipe)
        let original = try state.clip(id: input.clipID)
        recipe.globalOps.contrast = 1.12
        let fitted = ProposedGrade(recipe: recipe, label: "Reference match")
        let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: 2,
            clipID: original.id, baseGradeID: original.workingGradeID, candidates: [fitted],
            provenance: "deterministic_reference_fit_v1", referenceFacetsByCandidate: [fitted.id: [.contrast]])
        let gradeID = try XCTUnwrap(receipt.candidateGrades[fitted.id])
        let saved = try state.rememberGrade(projectID: project.id, expectedRevision: 2, clipID: original.id,
            gradeID: gradeID, sourcePreview: png, resultPreview: png,
            descriptor: Data(#"{"extractor_version":"tg-source-descriptor-1","source_mean_luminance_class":"dark"}"#.utf8))
        let learned = try XCTUnwrap(saved.themeVersionID)

        let reopened = try ProjectCoordinator(root: library)
        let gallery = try reopened.approvedOutcomeDetails(themeID: theme.id, versionID: learned)
        let example = try XCTUnwrap(gallery.first)
        XCTAssertEqual(gallery.count, 1)
        XCTAssertEqual(example.source?.name, "Beach.png")
        XCTAssertEqual(example.source?.profile, .sRGB)
        XCTAssertEqual(example.source?.mediaKind, .still)
        XCTAssertEqual(example.luminance, .dark)
        XCTAssertEqual(example.facets, [.contrast])
        XCTAssertEqual(example.grade?.id, gradeID)
        XCTAssertEqual(example.grade?.label, "Reference match")
        XCTAssertTrue(try reopened.approvedOutcomeDetails(themeID: theme.id, versionID: theme.currentVersionID).isEmpty)
        XCTAssertTrue(example.matches(mediaKind: .still, luminance: .dark, profile: .sRGB, facet: .contrast))
        XCTAssertFalse(example.matches(mediaKind: .video, luminance: .dark, profile: .sRGB, facet: .contrast))
        XCTAssertFalse(example.matches(mediaKind: .still, luminance: .mid, profile: .sRGB, facet: .contrast))
        XCTAssertFalse(example.matches(mediaKind: .still, luminance: .dark, profile: .rec709, facet: .contrast))
        XCTAssertFalse(example.matches(mediaKind: .still, luminance: .dark, profile: .sRGB, facet: .saturation))

        let bundle = root.appending(path: "Evidence.themegrade")
        _ = try reopened.exportProjectBundle(projectID: project.id, to: bundle)
        let destination = try ProjectCoordinator(root: root.appending(path: "Imported"))
        _ = try destination.importBundle(from: bundle)
        XCTAssertEqual(try destination.approvedOutcomeDetails(themeID: theme.id, versionID: learned), gallery)

        let detail = try XCTUnwrap(reopened.themeEvidenceDetails(themeID: theme.id, versionID: learned).first)
        XCTAssertEqual(detail.projectID, project.id)
        XCTAssertEqual(detail.scope, .theme)
        XCTAssertEqual(detail.clipID, original.id)
        XCTAssertEqual(detail.source?.id, original.sourceAssetID)
        XCTAssertEqual(detail.grade?.id, gradeID)
        XCTAssertEqual(detail.approvedExample?.id, example.id)
        XCTAssertNil(detail.reason)

        let revoked = try reopened.revokeFeedback(themeID: theme.id, expectedVersionID: learned,
            feedbackID: detail.id, reason: "This contrast is too strong")
        let successor = try XCTUnwrap(revoked.themeVersionID)
        let revocation = try XCTUnwrap(reopened.themeEvidenceDetails(themeID: theme.id, versionID: successor).first)
        XCTAssertEqual(revocation.reason, "This contrast is too strong")
        XCTAssertEqual(revocation.revokedEvidenceID, detail.id)
        XCTAssertTrue(try reopened.approvedOutcomeDetails(themeID: theme.id, versionID: successor).isEmpty)
        XCTAssertEqual(try reopened.project(id: project.id).themeVersionID, learned)

        _ = try reopened.rollbackTheme(themeID: theme.id, expectedVersionID: successor, targetVersionID: learned)
        XCTAssertEqual(try reopened.theme(id: theme.id).currentVersionID, learned)
        XCTAssertEqual(try reopened.themeEvidenceDetails(themeID: theme.id, versionID: learned).first?.id, detail.id)
        XCTAssertEqual(try reopened.clip(id: original.id).acceptedGradeID, gradeID)

        // A baseline remembered through the original API has no verified luminance or facet selections.
        let legacySaved = try reopened.rememberGrade(projectID: project.id, expectedRevision: saved.projectRevision,
            clipID: original.id, gradeID: original.workingGradeID, sourcePreview: png, resultPreview: png,
            descriptor: Data(#"{"schema_version":"1.0.0"}"#.utf8))
        let next = try XCTUnwrap(legacySaved.themeVersionID)
        let updated = try reopened.approvedOutcomeDetails(themeID: theme.id, versionID: next)
        let legacy = try XCTUnwrap(updated.first { $0.example.gradeID == original.workingGradeID })
        XCTAssertEqual(updated.count, 2)
        XCTAssertNil(legacy.luminance)
        XCTAssertNil(legacy.facets)
        XCTAssertTrue(legacy.matches(mediaKind: .still, luminance: nil, profile: .sRGB, facet: nil))
        XCTAssertFalse(legacy.matches(mediaKind: nil, luminance: .dark, profile: nil, facet: nil))
        XCTAssertFalse(legacy.matches(mediaKind: nil, luminance: nil, profile: nil, facet: .contrast))
        let other = try reopened.createTheme(name: "No shared examples")
        XCTAssertTrue(try reopened.approvedOutcomeDetails(themeID: other.id, versionID: other.currentVersionID).isEmpty)
        XCTAssertThrowsError(try reopened.approvedOutcomeDetails(themeID: other.id, versionID: learned))
    }

    private func makePNG() throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.25, green: 0.1, blue: 0.25, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let png = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(png, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(png))
        return data as Data
    }
}
