import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

@MainActor
struct ThemeSharingAppTests {
    /// Stands in for the analysis worker: the fit depends only on the bytes and options it receives, so equal
    /// inputs give an equal grade, and any difference in the shared look changes the grade.
    private final class Matcher: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: String?

        var inputs: String? { lock.withLock { seen } }

        func fit(_ payload: JSONValue, _ inputs: [WorkerInput]) throws -> JSONValue {
            var bytes = Data()
            for input in inputs { bytes.append(Data(input.reference["sha256"]?.stringValue?.utf8 ?? "".utf8)) }
            bytes.append(try CanonicalJSON.encode(payload["options"] ?? .null))
            bytes.append(try CanonicalJSON.encode(payload["reference_id"] ?? .null))
            let digest = ContentDigest.sha256(bytes)
            lock.withLock { seen = digest }
            let step = Double(Int(digest.prefix(2), radix: 16) ?? 0) / 255
            return try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: 1.05 + 0.3 * step))])
        }
    }

    private struct Adapted: Equatable {
        let matcherInputs: String
        let ops: OpsV1
        let pixels: [Float]
    }

    // N7-T01: the same photo adapted to the same example gets the same grade before and after a round trip.
    @Test func importedThemeGivesTheSamePhotoTheSameGrade() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let author = Studio(root: root.appending(path: "Author"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let authorState = try #require(author.coordinator)
        let theme = try authorState.createTheme(name: "Harbour")
        let teaching = try authorState.createProject(name: "Teaching", themeID: theme.id)
        author.selectProject(teaching.id)
        let example = try photo("Example", red: 0.7, in: root)
        author.importStill(example)
        let clip = try #require(author.clip)
        let look = try StillMedia.encode((0..<256).flatMap { [0.2, Float($0) / 256, 0.6, 1] }, width: 16, height: 16,
                                         preset: .png)
        _ = try authorState.rememberGrade(projectID: teaching.id, expectedRevision: authorState.project(id: teaching.id).revision,
            clipID: clip.id, gradeID: clip.workingGradeID, sourcePreview: Data(contentsOf: example), resultPreview: look,
            descriptor: Data(#"{"extractor_version":"tg-source-descriptor-1"}"#.utf8))
        let taught = try authorState.theme(id: theme.id)
        _ = try authorState.confirmThemeRule(themeID: theme.id, expectedVersionID: taught.currentVersionID,
                                             rule: ThemeRuleInput(target: "palette", preference: "Keep the water blue"))
        let bundle = root.appending(path: "Harbour.themegrade")
        _ = try authorState.exportThemeBundle(themeID: theme.id, versionID: authorState.theme(id: theme.id).currentVersionID,
                                              to: bundle)

        let recipient = Studio(root: root.appending(path: "Recipient"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let recipientState = try #require(recipient.coordinator)
        let imported = try recipientState.importThemeBundle(from: bundle)
        #expect(imported.theme == (try authorState.theme(id: theme.id)))
        #expect(imported.exampleCount == 1 && imported.ruleCount == 1)

        let target = try photo("Target", red: 0.25, in: root)
        let before = try await adapt(target, theme: theme.id, in: author)
        let after = try await adapt(target, theme: theme.id, in: recipient)
        #expect(before == after)
        #expect(before.ops != OpsV1.identity)
        try authorState.verifyIntegrity()
        try recipientState.verifyIntegrity()
    }

    @Test func exportAndImportWordingStaysPlain() {
        let full = ThemeBundleContents(themeName: "Dusk", versionOrdinal: 4, isCurrentVersion: true, exampleCount: 2,
                                       ruleCount: 1, imageCount: 4)
        #expect(ThemeSharingText.exportHint(full, lookOnly: false).contains("4 pictures"))
        #expect(ThemeSharingText.exportHint(full, lookOnly: true).hasPrefix("Only the 1 rule is shared."))
        let noRules = ThemeBundleContents(themeName: "Dusk", versionOrdinal: 2, isCurrentVersion: true, exampleCount: 1,
                                          ruleCount: 0, imageCount: 2)
        #expect(ThemeSharingText.exportHint(noRules, lookOnly: false).contains("Look only needs at least one rule"))
        #expect(ThemeSharingText.fileName("Day/Night: warm", lookOnly: true) == "Day-Night- warm (look only).themegrade")
        #expect(ThemeSharingText.importProblem(ThemeBundleIssue.alreadyInLibrary(name: "Dusk"))
            == ThemeBundleIssue.alreadyInLibrary(name: "Dusk").localizedDescription)
        #expect(ThemeSharingText.importProblem(PersistenceError.corrupt("Bundle manifest or entity checksum mismatch"))
            .hasPrefix("Nothing was imported."))
    }

    private func adapt(_ photo: URL, theme: UUID, in studio: Studio) async throws -> Adapted {
        let state = try #require(studio.coordinator)
        let project = try state.createProject(name: "Match", themeID: theme)
        studio.selectProject(project.id)
        studio.importStill(photo)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let example = try #require(try state.approvedExamples(projectID: project.id).first)
        let matcher = Matcher()
        studio.fitApprovedExample(example) { _, payload, inputs in try matcher.fit(payload, inputs) }
        let fit = try #require(studio.analysis?.task)
        await fit.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let candidate = try #require(studio.candidates.first { $0.label.hasPrefix("Adapt approved look") })
        let recipe = try state.recipe(gradeID: candidate.gradeID)
        let sample = try #require(studio.preview)
        let frame = try StillGradeFramePlan.render(sample, recipe: recipe, lut: nil, renderer: ColorRenderer(backend: .cpu),
                                                   plan: nil)
        return Adapted(matcherInputs: try #require(matcher.inputs), ops: recipe.globalOps, pixels: frame.rgba)
    }

    private func photo(_ title: String, red: Float, in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        let pixels: [Float] = (0..<256).flatMap { [red, Float($0) / 256, 0.4, 1] }
        try StillMedia.encode(pixels, width: 16, height: 16, preset: .png).write(to: url)
        return url
    }
}
