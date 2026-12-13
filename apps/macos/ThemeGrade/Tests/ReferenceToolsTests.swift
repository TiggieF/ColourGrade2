import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

@MainActor
struct ReferenceToolsTests {
    @Test func similarityDistinguishesColourDistributionsBrightnessContrastAndSaturation() throws {
        let grey = try scope([[0.5, 0.5, 0.5, 1]])
        let extremes = try scope([[0, 0, 0, 1], [1, 1, 1, 1]])
        let complementary = try scope([[1, 0, 0, 1], [0, 1, 1, 1]])
        let shifted = try scope([[0.7, 0.5, 0.5, 1]])
        #expect(grey.statistics.similarity(to: grey.statistics).score == 100)
        let tones = extremes.statistics.similarity(to: grey.statistics)
        #expect(tones.brightness < 0.005 && tones.colour == 0 && tones.saturation == 0)
        #expect(tones.contrast > 0.99 && tones.score < 70)
        let colours = complementary.statistics.similarity(to: grey.statistics)
        #expect(grey.mean == complementary.mean)
        #expect(colours.colour > 0.4 && colours.saturation > 0.99)
        #expect(colours == grey.statistics.similarity(to: complementary.statistics))
        #expect(shifted.statistics.similarity(to: grey.statistics).brightness > 0.03)
        let warnings = extremes.warnings(comparedWith: grey)
        #expect(warnings.contains { $0.contains("near black") })
        #expect(warnings.contains { $0.contains("near white") })
        #expect(shifted.warnings(comparedWith: grey).contains { $0.contains("cast") })
        #expect(complementary.warnings(comparedWith: grey).contains { $0.contains("saturation") })
    }

    @Test func mixedSetPersistsAndSendsSelectedPixelsAndStrengthToFit() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        var studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        studio.importStill(try photo("Source", red: 0.3, in: root))
        studio.facets = [.contrast]
        studio.importStill(try photo("Warm", red: 0.7, in: root), asReference: true)
        studio.selectIntensity(.subtle)
        let warm = try #require(studio.primaryReference)
        let pixels = try #require(studio.reference?.floatData)
        let old = try #require(studio.project)
        let first = try #require(old.activeReferenceSelectionID)
        let coolURL = try photo("Cool", red: 0.1, in: root)
        await studio.startStillImport(coolURL, asReference: true, appendReference: true)?.value
        studio.selectIntensity(.balanced)
        let cool = try #require(studio.primaryReference)
        #expect(studio.selectedReferences == [cool, warm] && cool.strength == 0.7 && warm.strength == 0.4)
        let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                  subdirectory: "Fixtures"))
        let source = try await VideoMedia.inspect(movie)
        let capture = try await VideoReferenceCapture.prepare(source: source, indices: [2], renderer: ColorRenderer(backend: .cpu))
        let project = try #require(studio.project)
        _ = try capture.publish(in: state, project: project, primary: 2, facets: ["palette"], strength: 0.6,
                                retaining: studio.savedReferenceInputs(project: project, state: state))
        try studio.refreshSavedReference()
        studio.selectIntensity(.strong)
        let frame = try #require(studio.primaryReference)
        #expect(frame.strength == 1 && frame.sampleIndex == 2)
        #expect(frame.sourceTime == source.frameIndex.samples[2].pts)
        studio.importStill(coolURL, asReference: true, appendReference: true)
        #expect(studio.error != nil && studio.selectedReferences == [frame, cool, warm])
        studio.error = nil
        studio.selectReference(warm.id)
        #expect(studio.strength == 0.4 && studio.facets == [.contrast])
        studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(studio.selectedReferences == [warm, frame, cool])
        #expect(try state.referenceSelection(projectID: old.id, versionID: first) == [warm])
        #expect(studio.reference?.floatData == pixels)
        studio.fitSelectedReference { _, payload, inputs in
            #expect(payload["reference_id"] == .uuid(warm.id))
            #expect(payload["options"]?["strength"] == .number(0.4))
            #expect(inputs.last?.reference["sha256"] == .string(ContentDigest.sha256(pixels)))
            return try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: 1.1))])
        }
        let fit = try #require(studio.analysis?.task)
        await fit.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        #expect(studio.candidates.contains { $0.label == "Reference match" })
        studio.removeSelectedReference()
        #expect(studio.candidates.isEmpty && studio.selectedReferences == [frame, cool])
        #expect(studio.facets == [.palette] && studio.strength == 1)
        try state.verifyIntegrity()
    }

    @Test func closestLookIsAnExplicitPinnedPreviewAndRejectsForeignRankings() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let sample = try photo("Portrait", red: 0.6, in: root)
        studio.importStill(sample)
        studio.approveWorking()
        studio.suggestExamples(previewClosest: true)
        #expect(studio.analysis == nil && studio.relevantOutcomeIDs == [])
        let project = try #require(studio.project)
        let clip = try #require(studio.clip)
        let descriptor: JSONValue = .object(["extractor_version": .string("tg-source-descriptor-1"),
                                             "source_asset_id": .uuid(clip.sourceAssetID)])
        let png = try Data(contentsOf: sample)
        _ = try state.rememberGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                    gradeID: clip.workingGradeID, sourcePreview: png, resultPreview: png,
                                    descriptor: CanonicalJSON.encode(descriptor))
        try studio.refreshProject()
        let example = try #require(try state.approvedExamples(projectID: project.id).first)
        studio.importStill(try photo("Another", red: 0.51, in: root))
        let before = try #require(studio.clip)
        let unrelated = UUIDv7.make()
        for selected in [unrelated, example.id] {
            studio.error = nil
            studio.suggestExamples(previewClosest: true) { _, payload, inputs in
                if payload["image"] != nil { return .object(["descriptor": descriptor]) }
                if let examples = payload["examples"]?.arrayValue {
                    #expect(inputs.isEmpty && examples.count == 1)
                    #expect(examples.first?["approved_example_id"] == .uuid(example.id))
                    return .object(["examples": .array([.object(["approved_example_id": .uuid(selected)])])])
                }
                #expect(payload["reference_id"] == .uuid(example.id) && selected == example.id)
                return try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: 1.12))])
            }
            while let task = studio.analysis?.task { await task.value }
            #expect(studio.clip?.workingGradeID == before.workingGradeID)
            if selected == unrelated {
                #expect(studio.error != nil && studio.candidates.isEmpty && studio.relevantOutcomeIDs == [])
            } else {
                try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
                #expect(studio.relevantOutcomeIDs == [example.id])
                #expect(studio.comparisonRequest?.exampleImage != nil && studio.primaryReference == nil)
                #expect(studio.candidates.contains { $0.label == "Adapt approved look" })
            }
        }
        #expect(try state.approvedExamples(projectID: project.id) == [example])
        try state.verifyIntegrity()
    }

    @Test func threeStrengthsUseIndependentFitsAndApplyOnlyTheChosenRecipe() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Source", red: 0.3, in: root))
        studio.facets = [.exposure]
        studio.strength = 0.2
        studio.importStill(try photo("Target", red: 0.65, in: root), asReference: true)
        let state = try #require(studio.coordinator)
        let base = try #require(studio.clip)
        let project = try #require(studio.project)
        studio.fitSelectedReference(alternatives: true) { scope, payload, _ in
            guard case .number(let strength) = payload["options"]?["strength"] else {
                throw WorkerError.protocolFailure
            }
            #expect(scope.gradeID == base.workingGradeID && scope.revision == project.revision)
            return try .object(["candidate_ops": CanonicalJSON.value(OpsV1(exposureEV: strength))])
        }
        while let task = studio.analysis?.task { await task.value }
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        #expect(studio.clip == base && studio.comparisonPair == nil && !studio.canCompareAgain)
        let choices = studio.candidates
        try #require(choices.count == 3)
        for (choice, option) in zip(choices, MatchIntensity.allCases) {
            #expect(choice.label.hasPrefix(option.rawValue))
            #expect(try state.recipe(gradeID: choice.gradeID).globalOps.exposureEV == option.strength)
        }
        studio.showComparisonCandidate(choices[1].gradeID)
        studio.applyCandidate(choices[1])
        #expect(studio.recipe?.globalOps.exposureEV == 0.7)
        #expect(studio.strength == 0.2 && studio.candidates.isEmpty)
        #expect(try state.approvedExamples(projectID: project.id).isEmpty)
        try state.verifyIntegrity()
    }

    private func scope(_ values: [[Float]]) throws -> ColourScope {
        let pixels = (0..<256).flatMap { values[$0 % values.count] }
        let image = try StillMedia.displayImage(pixels, width: 16, height: 16)
        return try #require(ColourScope.read(image))
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func photo(_ title: String, red: Float, in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        let pixels: [Float] = (0..<256).flatMap { [red, Float($0) / 256, 0.4, 1] }
        try StillMedia.encode(pixels, width: 16, height: 16, preset: .png).write(to: url)
        return url
    }
}
