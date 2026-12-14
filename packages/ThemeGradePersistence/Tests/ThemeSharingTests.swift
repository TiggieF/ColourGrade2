import Foundation
import ImageIO
import ThemeGradeContracts
import ThemeGradePersistence
import UniformTypeIdentifiers
import XCTest

/// N7 acceptance tests: share a theme as a bundle, with or without its example photos.
final class ThemeSharingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // N7-T01: export, import into a fresh library, and the look the theme gives a photo is unchanged.
    func testThemeRoundTripKeepsRulesExamplesAndEvidenceByteIdentical() throws {
        let author = try makeAuthor()
        let theme = try author.state.theme(id: author.themeID)
        let bundle = root.appending(path: "Dusk.themegrade")
        let exported = try author.state.exportThemeBundle(themeID: theme.id, versionID: theme.currentVersionID, to: bundle)
        XCTAssertNil(exported.projectID)
        XCTAssertTrue(exported.linkedAssetIDs.isEmpty == false, "The example's original stays linked, not copied")

        let recipient = try ProjectCoordinator(root: root.appending(path: "Fresh"))
        let imported = try recipient.importThemeBundle(from: bundle)
        XCTAssertNil(imported.renamedFrom)
        XCTAssertEqual(imported.theme, theme)
        XCTAssertEqual(imported.exampleCount, 1)
        XCTAssertEqual(imported.ruleCount, 2)
        XCTAssertTrue(try recipient.projects().isEmpty, "Supporting evidence never appears as an editable project")

        let version = theme.currentVersionID
        XCTAssertEqual(try recipient.themeVersions(themeID: theme.id), try author.state.themeVersions(themeID: theme.id))
        XCTAssertEqual(try recipient.themeRules(themeID: theme.id, versionID: version),
                       try author.state.themeRules(themeID: theme.id, versionID: version))
        XCTAssertEqual(try recipient.themeEvidence(themeID: theme.id, versionID: version),
                       try author.state.themeEvidence(themeID: theme.id, versionID: version))
        XCTAssertEqual(try recipient.approvedOutcomeDetails(themeID: theme.id, versionID: version),
                       try author.state.approvedOutcomeDetails(themeID: theme.id, versionID: version))
        let examples = try author.state.approvedExamples(themeID: theme.id, versionID: version)
        XCTAssertEqual(try recipient.approvedExamples(themeID: theme.id, versionID: version), examples)
        for example in examples {
            // These are the inputs Adapt and Find Similar give the matcher: the result preview is the target look,
            // the descriptor ranks examples and the recipe is the approved grade.
            for digest in [example.sourcePreviewDigest, example.resultPreviewDigest, example.descriptorDigest,
                           try author.state.grade(id: example.gradeID).recipeDigest] {
                XCTAssertEqual(try recipient.artifact(digest: digest), try author.state.artifact(digest: digest))
            }
            XCTAssertEqual(try recipient.recipe(gradeID: example.gradeID), try author.state.recipe(gradeID: example.gradeID))
        }

        // Exporting again from the recipient produces the same entity records and objects, byte for byte.
        let again = root.appending(path: "Again.themegrade")
        _ = try recipient.exportThemeBundle(themeID: theme.id, versionID: version, to: again)
        XCTAssertEqual(try Data(contentsOf: again.appending(path: "entities.json")),
                       try Data(contentsOf: bundle.appending(path: "entities.json")))
        XCTAssertEqual(try manifest(again)["object_digests"], try manifest(bundle)["object_digests"])
        try recipient.verifyIntegrity()
    }

    // N7-T02: a Look only bundle holds rules and no source or result images.
    func testLookOnlyBundleCarriesNoImagesAndStillPassesEveryImportCheck() throws {
        let author = try makeAuthor()
        let theme = try author.state.theme(id: author.themeID)
        let version = theme.currentVersionID
        let contents = try author.state.themeBundleContents(themeID: theme.id, versionID: version)
        XCTAssertEqual(contents.themeName, "Dusk")
        XCTAssertTrue(contents.isCurrentVersion)
        XCTAssertEqual(contents.exampleCount, 1)
        XCTAssertEqual(contents.ruleCount, 2)
        XCTAssertEqual(contents.versionOrdinal, try author.state.themeVersions(themeID: theme.id).first?.ordinal)

        let full = root.appending(path: "Full.themegrade")
        _ = try author.state.exportThemeBundle(themeID: theme.id, versionID: version, to: full)
        let fullImages = try imageObjects(in: full)
        XCTAssertEqual(fullImages.count, contents.imageCount, "The summary counts the pictures the full file carries")
        XCTAssertTrue(fullImages.contains(author.previewDigest), "A full bundle carries the example photo")

        let versionsBefore = try author.state.themeVersions(themeID: theme.id)
        let themesBefore = try author.state.themes(includeArchived: true)
        let look = root.appending(path: "Look.themegrade")
        let result = try author.state.exportThemeLookBundle(themeID: theme.id, versionID: version, to: look)
        XCTAssertTrue(result.linkedAssetIDs.isEmpty)
        XCTAssertNotEqual(result.themeID, theme.id, "Look only is a copy with fresh IDs")
        XCTAssertEqual(try author.state.themes(includeArchived: true), themesBefore, "Exporting adds no theme here")
        XCTAssertEqual(try author.state.themeVersions(themeID: theme.id), versionsBefore)

        XCTAssertEqual(try imageObjects(in: look), [])
        let objects = try objectFiles(in: look)
        XCTAssertFalse(objects.isEmpty)
        for file in objects {
            let bytes = try Data(contentsOf: file)
            XCTAssertFalse(Self.looksLikePicture(bytes), "\(file.lastPathComponent) is an image")
            XCTAssertFalse([author.previewDigest, author.resultDigest].contains(ContentDigest.sha256(bytes)))
        }
        let lookManifest = try manifest(look)
        XCTAssertEqual(lookManifest["originals"], .array([]))
        XCTAssertEqual(lookManifest["kind"], .string("theme"))
        let tables = try entityTables(look)
        XCTAssertEqual(Set(tables.keys), ["themes", "theme_versions", "feedback_events", "theme_rules", "theme_rule_members",
                                          "theme_feedback_members", "blob_records", "blob_edges"])
        for row in tables["blob_records"]?.arrayValue ?? [] {
            XCTAssertEqual(row["media_type"], .string("application/json"))
        }
        for row in tables["feedback_events"]?.arrayValue ?? [] {
            XCTAssertEqual(row["kind"], .string("theme_rule_confirmed"))
            XCTAssertEqual(row["project_id"], .null)
            XCTAssertEqual(row["grade_version_id"], .null)
        }

        let recipient = try ProjectCoordinator(root: root.appending(path: "Recipient"))
        let imported = try recipient.importThemeBundle(from: look)
        try recipient.verifyIntegrity()
        XCTAssertEqual(imported.theme.name, "Dusk")
        XCTAssertEqual(imported.exampleCount, 0)
        XCTAssertEqual(imported.ruleCount, 2)
        let copied = try recipient.themeRules(themeID: imported.theme.id, versionID: imported.theme.currentVersionID)
        let source = try author.state.themeRules(themeID: theme.id, versionID: version)
        XCTAssertEqual(copied.map(\.input), source.map(\.input))
        XCTAssertEqual(copied.map(\.copiedFromThemeID), source.map { _ in theme.id })
        XCTAssertEqual(copied.map(\.copiedFromRuleID), source.map { Optional($0.id) })
        XCTAssertTrue(try recipient.approvedExamples(themeID: imported.theme.id,
                                                     versionID: imported.theme.currentVersionID).isEmpty)
    }

    func testLookOnlyRefusesAThemeWithoutRules() throws {
        let state = try ProjectCoordinator(root: root.appending(path: "Library"))
        let empty = try state.createTheme(name: "Empty")
        let look = root.appending(path: "Empty.themegrade")
        XCTAssertThrowsError(try state.exportThemeLookBundle(themeID: empty.id, versionID: empty.currentVersionID, to: look)) {
            XCTAssertEqual($0 as? ThemeBundleIssue, .noRulesToShare)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: look.path))
    }

    // N7-T03: an import never merges into or changes an existing theme.
    func testImportedThemesStayIsolatedFromExistingThemes() throws {
        let author = try makeAuthor()
        let theme = try author.state.theme(id: author.themeID)
        let bundle = root.appending(path: "Dusk.themegrade")
        _ = try author.state.exportThemeBundle(themeID: theme.id, versionID: theme.currentVersionID, to: bundle)

        // Same name, different IDs: a separate theme arrives and is renamed so both can be told apart.
        let recipient = try ProjectCoordinator(root: root.appending(path: "Recipient"))
        let local = try recipient.createTheme(name: "dusk")
        _ = try recipient.confirmThemeRule(themeID: local.id, expectedVersionID: local.currentVersionID,
                                           rule: ThemeRuleInput(target: "palette", preference: "Warm skin"))
        let localBefore = try snapshot(of: local.id, in: recipient)
        let first = try recipient.importThemeBundle(from: bundle)
        XCTAssertEqual(first.theme.id, theme.id)
        XCTAssertEqual(first.renamedFrom, "Dusk")
        XCTAssertEqual(first.theme.name, "Dusk (imported)")
        XCTAssertEqual(try snapshot(of: local.id, in: recipient), localBefore)
        XCTAssertEqual(try recipient.themeRules(themeID: theme.id, versionID: theme.currentVersionID),
                       try author.state.themeRules(themeID: theme.id, versionID: theme.currentVersionID))

        // The same theme again is refused with a reason; neither theme changes.
        let importedBefore = try snapshot(of: theme.id, in: recipient)
        XCTAssertThrowsError(try recipient.importThemeBundle(from: bundle)) {
            XCTAssertEqual($0 as? ThemeBundleIssue, .alreadyInLibrary(name: "Dusk (imported)"))
            XCTAssertTrue($0.localizedDescription.contains("wasn’t imported again"))
        }
        XCTAssertThrowsError(try recipient.importBundle(from: bundle)) {
            XCTAssertEqual($0 as? ThemeBundleIssue, .alreadyInLibrary(name: "Dusk (imported)"))
        }
        XCTAssertEqual(try snapshot(of: theme.id, in: recipient), importedBefore)
        XCTAssertEqual(try snapshot(of: local.id, in: recipient), localBefore)
        XCTAssertEqual(try recipient.themes(includeArchived: true).count, 2)

        // Back into the library it came from: refused, and the original is untouched.
        let authorBefore = try snapshot(of: theme.id, in: author.state)
        XCTAssertThrowsError(try author.state.importThemeBundle(from: bundle)) {
            XCTAssertEqual($0 as? ThemeBundleIssue, .alreadyInLibrary(name: "Dusk"))
        }
        XCTAssertEqual(try snapshot(of: theme.id, in: author.state), authorBefore)

        // A Look only copy has fresh IDs, so it arrives beside the original as its own theme.
        let look = root.appending(path: "Look.themegrade")
        _ = try author.state.exportThemeLookBundle(themeID: theme.id, versionID: theme.currentVersionID, to: look)
        let copy = try author.state.importThemeBundle(from: look)
        XCTAssertNotEqual(copy.theme.id, theme.id)
        XCTAssertEqual(copy.theme.name, "Dusk (imported)")
        XCTAssertEqual(try snapshot(of: theme.id, in: author.state), authorBefore)
        let second = root.appending(path: "Second look.themegrade")
        _ = try author.state.exportThemeLookBundle(themeID: theme.id, versionID: theme.currentVersionID, to: second)
        XCTAssertEqual(try author.state.importThemeBundle(from: second).theme.name, "Dusk (imported 2)")
        try author.state.verifyIntegrity()
        try recipient.verifyIntegrity()

        // Import Theme refuses a project bundle before copying anything.
        let projectBundle = root.appending(path: "Project.themegrade")
        _ = try author.state.exportProjectBundle(projectID: author.projectID, to: projectBundle)
        let other = try ProjectCoordinator(root: root.appending(path: "Other"))
        XCTAssertThrowsError(try other.importThemeBundle(from: projectBundle)) {
            XCTAssertEqual($0 as? ThemeBundleIssue, .notATheme)
        }
        XCTAssertTrue(try other.projects().isEmpty)
        XCTAssertTrue(try other.themes(includeArchived: true).isEmpty)
    }

    // N7-T04: tampered, truncated and oversized theme bundles are refused with a reason and import nothing.
    func testDamagedThemeBundlesAreRefusedWithoutPartialImport() throws {
        let author = try makeAuthor()
        let theme = try author.state.theme(id: author.themeID)
        let good = root.appending(path: "Good.themegrade")
        _ = try author.state.exportThemeBundle(themeID: theme.id, versionID: theme.currentVersionID, to: good)
        let recipient = try ProjectCoordinator(root: root.appending(path: "Recipient"))
        let local = try recipient.createTheme(name: "Local")
        let localBefore = try snapshot(of: local.id, in: recipient)
        let previewPath = objectPath(author.previewDigest)
        let total = try objectFiles(in: good).reduce(Int64(0)) { $0 + Int64(try Data(contentsOf: $1).count) }
            + ["manifest.json", "entities.json", "checksums.json"].reduce(Int64(0)) {
                $0 + Int64(try Data(contentsOf: good.appending(path: $1)).count)
            }

        let cases: [(String, Int64?, (URL) throws -> Void)] = [
            ("tampered entities", nil, { bundle in
                let url = bundle.appending(path: "entities.json")
                let text = try XCTUnwrap(String(data: Data(contentsOf: url), encoding: .utf8))
                try Data(text.replacingOccurrences(of: "\"Dusk\"", with: "\"Dawn\"").utf8).write(to: url)
            }),
            ("tampered photo", nil, { bundle in
                let url = bundle.appending(path: previewPath)
                var bytes = try Data(contentsOf: url)
                bytes[bytes.count / 2] ^= 0xFF
                try bytes.write(to: url)
            }),
            ("re-signed entities missing a rule", nil, { bundle in
                try self.rewriteEntities(bundle) { tables in
                    tables["theme_rules"] = .array(Array((tables["theme_rules"]?.arrayValue ?? []).dropFirst()))
                }
            }),
            ("truncated photo", nil, { bundle in
                let url = bundle.appending(path: previewPath)
                let bytes = try Data(contentsOf: url)
                try bytes.prefix(bytes.count / 2).write(to: url)
            }),
            ("missing photo", nil, { bundle in
                try FileManager.default.removeItem(at: bundle.appending(path: previewPath))
            }),
            ("truncated entities", nil, { bundle in
                let url = bundle.appending(path: "entities.json")
                let bytes = try Data(contentsOf: url)
                try bytes.prefix(bytes.count / 2).write(to: url)
            }),
            ("oversized for the limit", total - 1, { _ in }),
            ("oversized entities", nil, { bundle in
                let url = bundle.appending(path: "entities.json")
                var bytes = try Data(contentsOf: url)
                bytes.append(Data(repeating: 0x20, count: 64 * 1024 * 1024 + 1 - bytes.count))
                try bytes.write(to: url)
            }),
            ("unexpected extra file", nil, { bundle in
                try Data(count: 1024).write(to: bundle.appending(path: "objects/extra.bin"))
            })
        ]
        for (name, limit, damage) in cases {
            let bundle = root.appending(path: "\(name).themegrade")
            try FileManager.default.copyItem(at: good, to: bundle)
            try damage(bundle)
            XCTAssertThrowsError(try recipient.importThemeBundle(from: bundle, maxBytes: limit ?? 50 * 1024 * 1024 * 1024),
                                 name) { error in
                XCTAssertFalse(error.localizedDescription.isEmpty, name)
                print("N7-T04 \(name): \(error.localizedDescription)")
                XCTAssertNotNil(error as? PersistenceError, "\(name): \(error)")
            }
            XCTAssertThrowsError(try recipient.theme(id: theme.id), "\(name) left a partial theme")
            XCTAssertEqual(try recipient.themes(includeArchived: true).map(\.id), [local.id], name)
            XCTAssertTrue(try recipient.projects().isEmpty, name)
            XCTAssertEqual(try snapshot(of: local.id, in: recipient), localBefore, name)
            try recipient.verifyIntegrity()
        }

        // The refusals left nothing behind that blocks a clean import.
        let imported = try recipient.importThemeBundle(from: good, maxBytes: total)
        XCTAssertEqual(imported.theme.id, theme.id)
        try recipient.verifyIntegrity()
    }

    // MARK: - Fixture

    private struct Author {
        let state: ProjectCoordinator
        let themeID: UUID
        let projectID: UUID
        let previewDigest: String
        let resultDigest: String
    }

    /// A theme with one taught example photo and two confirmed rules.
    private func makeAuthor() throws -> Author {
        let state = try ProjectCoordinator(root: root.appending(path: "Author"))
        let theme = try state.createTheme(name: "Dusk")
        let project = try state.createProject(name: "Coast", themeID: theme.id)
        let png = try makePNG(red: 0.25)
        let url = root.appending(path: "Beach.png")
        try png.write(to: url)
        let input = StillAssetInput(url: url, width: 2, height: 2, profile: .sRGB)
        var recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
        _ = try state.importStill(projectID: project.id, expectedRevision: 1, asset: input, recipe: recipe)
        let clip = try state.clip(id: input.clipID)
        recipe.globalOps.contrast = 1.12
        let fitted = ProposedGrade(recipe: recipe, label: "Reference match")
        let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: 2,
            clipID: clip.id, baseGradeID: clip.workingGradeID, candidates: [fitted],
            provenance: "deterministic_reference_fit_v1", referenceFacetsByCandidate: [fitted.id: [.contrast]])
        let gradeID = try XCTUnwrap(receipt.candidateGrades[fitted.id])
        let result = try makePNG(red: 0.6)
        let saved = try state.rememberGrade(projectID: project.id, expectedRevision: 2, clipID: clip.id,
            gradeID: gradeID, sourcePreview: png, resultPreview: result,
            descriptor: Data(#"{"extractor_version":"tg-source-descriptor-1","source_mean_luminance_class":"dark"}"#.utf8))
        var version = try XCTUnwrap(saved.themeVersionID)
        for rule in [ThemeRuleInput(target: "palette", preference: "Keep skies teal"),
                     ThemeRuleInput(target: "specific_parameter", preference: "Never brighter than half a stop",
                                    parameterPath: "/global_ops/0/params/ev", constraintOperator: "maximum",
                                    constraintValue: 0.5)] {
            version = try XCTUnwrap(state.confirmThemeRule(themeID: theme.id, expectedVersionID: version, rule: rule)
                .themeVersionID)
        }
        XCTAssertEqual(try state.theme(id: theme.id).currentVersionID, version)
        return Author(state: state, themeID: theme.id, projectID: project.id,
                      previewDigest: ContentDigest.sha256(png), resultDigest: ContentDigest.sha256(result))
    }

    private struct ThemeSnapshot: Equatable {
        let theme: ThemeRecord
        let versions: [ThemeVersionRecord]
        let rules: [ThemeRuleRecord]
        let examples: [ApprovedExampleRecord]
    }

    private func snapshot(of themeID: UUID, in state: ProjectCoordinator) throws -> ThemeSnapshot {
        let theme = try state.theme(id: themeID)
        return ThemeSnapshot(theme: theme, versions: try state.themeVersions(themeID: themeID),
                             rules: try state.themeRules(themeID: themeID, versionID: theme.currentVersionID),
                             examples: try state.approvedExamples(themeID: themeID, versionID: theme.currentVersionID))
    }

    private func makePNG(red: CGFloat) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0.1, blue: 0.25, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let png = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(png, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(png))
        return data as Data
    }

    // MARK: - Bundle inspection

    private func objectPath(_ digest: String) -> String {
        "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)"
    }

    private func objectFiles(in bundle: URL) throws -> [URL] {
        let objects = bundle.appending(path: "objects")
        guard let walker = FileManager.default.enumerator(at: objects, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        return try walker.compactMap { $0 as? URL }.filter {
            try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
    }

    /// Objects the entity records describe as pictures, by digest.
    private func imageObjects(in bundle: URL) throws -> Set<String> {
        let records = try entityTables(bundle)["blob_records"]?.arrayValue ?? []
        return Set(records.compactMap { row -> String? in
            guard let type = row["media_type"]?.stringValue,
                  type.hasPrefix("image/") || type == "application/x-themegrade-rgbaf32le" else { return nil }
            return row["sha256"]?.stringValue
        })
    }

    private static func looksLikePicture(_ bytes: Data) -> Bool {
        let signatures: [[UInt8]] = [[0x89, 0x50, 0x4E, 0x47], [0xFF, 0xD8, 0xFF], [0x47, 0x49, 0x46, 0x38],
                                     [0x49, 0x49, 0x2A, 0x00], [0x4D, 0x4D, 0x00, 0x2A], [0x42, 0x4D]]
        let head = Array(bytes.prefix(12))
        if signatures.contains(where: { head.starts(with: $0) }) { return true }
        return head.count >= 12 && Array(head[4..<8]) == Array("ftyp".utf8)
    }

    private func manifest(_ bundle: URL) throws -> [String: JSONValue] {
        try CanonicalJSON.decode([String: JSONValue].self, from: Data(contentsOf: bundle.appending(path: "manifest.json")))
    }

    private func entityTables(_ bundle: URL) throws -> [String: JSONValue] {
        let entities = try CanonicalJSON.decode([String: JSONValue].self,
                                                from: Data(contentsOf: bundle.appending(path: "entities.json")))
        guard case let .object(tables)? = entities["tables"] else { throw ContractError.invalid("Missing entity tables") }
        return tables
    }

    /// Edits entities.json and recomputes its checksum, as a deliberate forger would.
    private func rewriteEntities(_ bundle: URL, _ edit: (inout [String: JSONValue]) -> Void) throws {
        let entitiesURL = bundle.appending(path: "entities.json")
        let checksumURL = bundle.appending(path: "checksums.json")
        var entities = try CanonicalJSON.decode([String: JSONValue].self, from: Data(contentsOf: entitiesURL))
        var tables = try entityTables(bundle)
        edit(&tables)
        entities["tables"] = .object(tables)
        let rewritten = try CanonicalJSON.encode(JSONValue.object(entities))
        try rewritten.write(to: entitiesURL)
        var checksums = try CanonicalJSON.decode([String: JSONValue].self, from: Data(contentsOf: checksumURL))
        guard case var .object(files)? = checksums["files"] else { throw ContractError.invalid("Missing checksum list") }
        files["entities.json"] = .string(ContentDigest.sha256(rewritten))
        checksums["files"] = .object(files)
        try CanonicalJSON.encode(JSONValue.object(checksums)).write(to: checksumURL)
    }
}
