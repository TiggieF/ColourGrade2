import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct MatchInputTests {
    @Test(arguments: [false, true])
    func developedPairSurvivesPortableReopen(videoSource: Bool) async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try CameraTestFixtures.make(in: root.appending(path: "Originals"))
        let studio = Studio(root: root.appending(path: "Author"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let input = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                   subdirectory: "Fixtures"))
        let movie = try await CameraDevelopment.prepare(input: input, route: .logVideo, library: studio.root,
            cube: original.cube, profile: "Synthetic Log / Test gamut")
        let still = try await CameraDevelopment.prepare(input: original.dng, route: .rawPhoto,
                                                        library: studio.root, exposure: 0.5)
        try await movie.verifyForImport()
        try await still.verifyForImport()
        let video = VideoStudio(studio: studio)
        if videoSource {
            video.open(movie.url, expectedDigest: movie.record.outputSHA256,
                       development: try CanonicalJSON.encode(movie.record))
            await video.operation?.value
            await video.frameTask?.value
            try #require(video.canUseSource, Comment(rawValue: video.issue ?? "Video import failed"))
            studio.importStill(still.url, asReference: true)
        }
        let task = studio.startStillImport(still.url, asReference: videoSource, appendReference: videoSource,
                                           expectedDigest: still.record.outputSHA256,
                                           development: try CanonicalJSON.encode(still.record))
        await task?.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? "Still import failed"))
        let clip = try #require(studio.clip)
        if !videoSource { studio.importStill(still.url, asReference: true) }
        let project = try #require(studio.project)
        if !videoSource {
            let source = try #require(movie.movie)
            let frame = try await VideoReferenceCapture.prepare(source: source, indices: [2],
                                                                renderer: ColorRenderer(backend: .cpu))
            _ = try frame.publish(in: state, project: project, primary: 2, facets: ["palette"], strength: 0.7,
                                  retaining: studio.savedReferenceInputs(project: project, state: state),
                                  development: try CanonicalJSON.encode(movie.record))
            try studio.refreshSavedReference()
            #expect(studio.primaryReference?.sourceTime == source.frameIndex.samples[2].pts)
        }
        let reference = try #require(studio.primaryReference)
        let copy = root.appending(path: "Pair.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: copy, mediaPolicy: .includeSources)
        let restored = try ProjectCoordinator(root: root.appending(path: "Recipient"))
        _ = try restored.importBundle(from: copy)
        let references = try restored.referenceSelection(projectID: project.id)
        try #require(references.count == 2 && references == studio.selectedReferences)
        // The same PNG also entered by normal import. Its camera settings must
        // never be inferred by a digest lookup or copied from the active asset.
        let ordinary = try MatchInput(library: restored, asset: restored.asset(id: references[1].sourceAssetID))
        #expect(ordinary.development == nil && ordinary.asset.sha256 == still.record.outputSHA256)
        let source = try MatchInput(library: restored, asset: restored.asset(id: clip.sourceAssetID))
        let target = try MatchInput(library: restored, asset: restored.asset(id: reference.sourceAssetID))
        for (item, expected) in [(source, videoSource ? movie : still), (target, videoSource ? still : movie)] {
            let saved = try #require(item.development)
            #expect(try CanonicalJSON.encode(saved) == CanonicalJSON.encode(expected.record))
            #expect(item.asset.sha256 == expected.record.outputSHA256)
        }
        let recipe = try restored.recipe(gradeID: clip.workingGradeID)
        #expect(recipe.globalLUT == nil && recipe.globalOps == .identity)
        try restored.verifyIntegrity()
    }

    @Test func rejectSwappedRenditionAndAlteredTransformBeforePublication() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try CameraTestFixtures.make(in: root.appending(path: "Originals"))
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let still = try await CameraDevelopment.prepare(input: fixture.dng, route: .rawPhoto, library: studio.root)
        let alternate = try await CameraDevelopment.prepare(input: fixture.dng, route: .rawPhoto,
                                                            library: studio.root, exposure: 1)
        studio.importStill(still.url)
        let state = try #require(studio.coordinator)
        let asset = try #require(studio.asset)
        #expect(try MatchInput(library: state, asset: asset).development == nil)
        let before = studio.project
        let json = try CanonicalJSON.encode(still.record)
        let tampered = String(decoding: json, as: UTF8.self)
            .replacingOccurrences(of: still.record.transformSHA256, with: still.record.outputSHA256)
        for invalid in [try CanonicalJSON.encode(alternate.record), Data(tampered.utf8)] {
            studio.error = nil
            await studio.startStillImport(still.url, asReference: true, expectedDigest: asset.sha256,
                                          development: invalid)?.value
            #expect(studio.error?.contains("camera record") == true)
            #expect(studio.primaryReference == nil && studio.project == before)
        }
        try state.verifyIntegrity()
    }
}
