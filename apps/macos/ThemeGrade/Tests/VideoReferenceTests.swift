import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct VideoReferenceTests {
    @Test func rotatedVFRSegmentPublishesItsExactFramesAndExplicitPrimary() async throws {
        let (library, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: library) }
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Reference test")
        let project = try state.createProject(name: "Rotated VFR", themeID: theme.id)
        let source = try await VideoMedia.inspect(url)
        let renderer = try ColorRenderer()
        let selected = try VideoReferenceCapture.representativeSamples(in: source.frameIndex, from: 0, through: 4)
        #expect(selected == [0, 2, 4])
        let capture = try await VideoReferenceCapture.prepare(source: source, indices: selected, renderer: renderer)
        let receipt = try capture.publish(in: state, project: project, primary: 4, facets: ["palette"], strength: 0.6)
        #expect(receipt.afterRevision == project.revision + 1)

        let reopened = try ProjectCoordinator(root: library)
        let records = try reopened.referenceSelection(projectID: project.id)
        #expect(records.map(\.sampleIndex) == [4, 0, 2])
        #expect(records.map(\.sourceTime) == [
            try RationalTime(ticks: 3, timescale: 10),
            try RationalTime(ticks: 0, timescale: 1),
            try RationalTime(ticks: 2, timescale: 15)
        ])
        #expect(Set(records.map(\.sourceAssetID)).count == 1)
        #expect(Set(records.map(\.imageDigest)).count == 3)
        for record in records {
            let image = try StillMedia.open(reopened.artifact(digest: record.imageDigest))
            #expect(image.width == 16 && image.height == 32 && image.orientation == 1)
            #expect(record.facets == ["palette"] && record.strength == 0.6)
        }
        try reopened.verifyIntegrity()
    }

    @Test func reopeningAndEditingPrimaryOptionsRetainsFrozenFrameSet() async throws {
        let (library, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: library) }
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Reference test")
        let project = try state.createProject(name: "Reference options", themeID: theme.id)
        let source = try await VideoMedia.inspect(url)
        let capture = try await VideoReferenceCapture.prepare(source: source, indices: [0, 2, 4], renderer: ColorRenderer())
        let receipt = try capture.publish(in: state, project: project, primary: 2, facets: ["palette"], strength: 0.8)
        let version = try #require(receipt.referenceSelectionID)
        let frozen = try state.referenceSelection(projectID: project.id, versionID: version)

        let studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer() })
        #expect(studio.primaryReference?.sampleIndex == 2)
        #expect(studio.selectedReferences == frozen)
        #expect(studio.reference?.sourceDigest == frozen.first?.imageDigest)
        studio.facets = [.contrast]
        studio.strength = 0.5
        try studio.saveReferenceOptions()

        let active = try state.referenceSelection(projectID: project.id)
        #expect(active.map(\.id) == frozen.map(\.id))
        #expect(active.map(\.imageDigest) == frozen.map(\.imageDigest))
        #expect(active.map(\.sourceTime) == frozen.map(\.sourceTime))
        #expect(active.first?.facets == ["contrast"])
        #expect(active.first?.strength == 0.5)
        #expect(active.dropFirst() == frozen.dropFirst())
        #expect(try state.referenceSelection(projectID: project.id, versionID: version) == frozen)
    }

    @Test func singleFrameRouteKeepsTheRequestedPresentationTimestamp() async throws {
        let (library, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: library) }
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Reference test")
        let project = try state.createProject(name: "Single frame", themeID: theme.id)
        let source = try await VideoMedia.inspect(url)
        let renderer = try ColorRenderer()
        #expect(try VideoReferenceCapture.representativeSamples(in: source.frameIndex, from: 1, through: 4) == [1, 3, 4])
        #expect(try VideoReferenceCapture.representativeSamples(in: source.frameIndex, from: 2, through: 3) == [2, 3])
        #expect(throws: ContractError.self) {
            try VideoReferenceCapture.representativeSamples(in: source.frameIndex, from: 3, through: 2)
        }
        let capture = try await VideoReferenceCapture.prepare(source: source, indices: [3], renderer: renderer)
        #expect(throws: ContractError.self) {
            try capture.publish(in: state, project: project, primary: 2, facets: ["palette"], strength: 1)
        }
        _ = try capture.publish(in: state, project: project, primary: 3, facets: ["palette"], strength: 1)
        let records = try state.referenceSelection(projectID: project.id)
        #expect(records.map(\.sampleIndex) == [3])
        #expect(records.map(\.sourceTime) == [try RationalTime(ticks: 1, timescale: 6)])
    }

    @Test func delayedPhotoChoiceCannotReplaceTheReferenceAfterProjectOrRevisionChanges() async throws {
        _ = try await NativeCapabilities.current()
        let library = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        defer { try? FileManager.default.removeItem(at: library) }
        let photo = library.appending(path: "Reference.png")
        try StillMedia.encode([0.25, 0.5, 0.75, 1], width: 1, height: 1, preset: .png).write(to: photo)
        let state = try #require(studio.coordinator)
        studio.createProject("Reference owner")
        let owner = try #require(studio.project)
        studio.importStill(photo, asReference: true, expectedReferenceProject: owner)
        let selection = try state.referenceSelection(projectID: owner.id)
        let reference = try #require(selection.first)
        #expect(reference.mediaKind == .still && reference.sampleIndex == nil)
        let current = try #require(studio.project)
        #expect(current.revision > owner.revision)

        studio.importStill(photo, asReference: true, expectedReferenceProject: owner)
        #expect(studio.error?.contains("project changed") == true)
        #expect(try state.referenceSelection(projectID: owner.id) == selection)

        studio.createProject("Other project")
        let other = try #require(studio.project)
        studio.error = nil
        studio.importStill(photo, asReference: true, expectedReferenceProject: current)
        #expect(studio.error?.contains("project changed") == true)
        #expect(try state.referenceSelection(projectID: other.id).isEmpty)
        #expect(try state.referenceSelection(projectID: owner.id) == selection)
    }

    @Test func cancellationStaleRevisionAndSourceReplacementPreserveTheActiveSelection() async throws {
        let (library, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: library) }
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Reference test")
        let original = try state.createProject(name: "Keep prior selection", themeID: theme.id)
        let source = try await VideoMedia.inspect(url)
        let renderer = try ColorRenderer()
        let initial = try await VideoReferenceCapture.prepare(source: source, indices: [1], renderer: renderer)
        let receipt = try initial.publish(in: state, project: original, primary: 1, facets: ["palette"], strength: 1)
        let current = try state.project(id: original.id)
        let frozen = try state.referenceSelection(projectID: current.id)
        let capture = try await VideoReferenceCapture.prepare(source: source, indices: [0, 2, 4], renderer: renderer)
        let cancelled = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return try capture.publish(in: state, project: current, primary: 0, facets: ["palette"], strength: 1)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(throws: PersistenceError.stale(expected: original.revision, actual: current.revision)) {
            try capture.publish(in: state, project: original, primary: 0, facets: ["palette"], strength: 1)
        }

        // Replace the file with another valid, same-size movie with the same presentation timestamps.
        // Changing an encoder identification string does not change the coded frames.
        var substituted = try Data(contentsOf: url)
        let encoder = try #require(substituted.range(of: Data("x264 - core".utf8)))
        substituted[encoder.lowerBound] = UInt8(ascii: "X")
        try substituted.write(to: url, options: .atomic)
        let replacement = try await VideoMedia.inspect(url)
        #expect(replacement.sha256 != source.sha256 && replacement.byteLength == source.byteLength)
        #expect(replacement.frameIndex == source.frameIndex)
        await #expect(throws: VideoMediaError.self) {
            try await VideoReferenceCapture.prepare(source: source, indices: [0, 2, 4], renderer: renderer)
        }
        #expect(throws: VideoMediaError.self) {
            try capture.publish(in: state, project: current, primary: 0, facets: ["palette"], strength: 1)
        }
        let reopened = try ProjectCoordinator(root: library)
        #expect(try reopened.project(id: current.id).activeReferenceSelectionID == receipt.referenceSelectionID)
        #expect(try reopened.referenceSelection(projectID: current.id) == frozen)
    }

    private func fixture() throws -> (URL, URL) {
        // Generated SDR H.264, 32×16, with a 90-degree display matrix.
        // FFprobe independently gives PTS 0, 1, 4, 5 and 9 in units of 1/30 second.
        let input = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                    subdirectory: "Fixtures"))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: input.lastPathComponent)
        try FileManager.default.copyItem(at: input, to: url)
        return (root, url)
    }
}
