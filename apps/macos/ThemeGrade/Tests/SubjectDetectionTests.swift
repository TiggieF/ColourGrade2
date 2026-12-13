import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
@testable import ThemeGrade

struct SubjectDetectionTests {
    @Test func visionCoordinatesFlipOnceAndClipAtTheSourceEdge() throws {
        let face = try #require(SubjectCandidate(kind: .face,
            visionBox: CGRect(x: 0.25, y: 0.6, width: 0.5, height: 0.3), confidence: 0.9))
        #expect(face.bounds == StillReferenceRectangle(250_000, 100_000, 750_000, 400_000))
        let person = try #require(SubjectCandidate(kind: .person,
            visionBox: CGRect(x: -0.04, y: 0.15, width: 0.3, height: 0.9), confidence: 0.8))
        #expect(person.bounds == StillReferenceRectangle(0, 0, 260_000, 850_000))
        for rect in [CGRect.zero, CGRect(x: CGFloat.nan, y: 0, width: 0.3, height: 0.4),
                     CGRect(x: 1.2, y: 0.4, width: 0.3, height: 0.3),
                     CGRect(x: 0.2, y: 0.2, width: 0.001, height: 0.2),
                     CGRect(x: -0.45, y: 0.1, width: 0.5, height: 0.6)] {
            #expect(SubjectCandidate(kind: .face, visionBox: rect, confidence: 1) == nil)
        }
        let box = CGRect(x: 0, y: 0, width: 1, height: 1)
        #expect(SubjectCandidate(kind: .person, visionBox: box, confidence: .nan) == nil)
        #expect(SubjectCandidate(kind: .face, visionBox: box, confidence: 0.2) == nil)
    }

    @Test func visionFindsNoSubjectInAnEmptyFrameAndObservesCancellation() async throws {
        let rgba = [Float](repeating: 1, count: 320 * 240 * 4)
        let image = try StillMedia.displayImage(rgba, width: 320, height: 240)
        let cancelled = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SubjectCandidate.find(in: image)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(try SubjectCandidate.find(in: image).isEmpty)
    }

    @MainActor @Test func selectedCandidateOnlyStagesADraftOnItsOriginalPausedFrame() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                    subdirectory: "Fixtures"))
        let studio = Studio(root: root, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        video.open(fixture)
        await video.operation?.value
        await video.frameTask?.value
        try #require(video.readyForMaskDrawing)
        let editor = VideoMaskEditor()
        let tracked = VideoTrackedMaskEditor()
        editor.load(video.manualMaskFrame, from: video)
        let initial = try #require(studio.project)
        let state = try #require(studio.coordinator)
        let box = try #require(SubjectCandidate(kind: .face,
            visionBox: CGRect(x: 0.25, y: 0.6, width: 0.5, height: 0.3), confidence: 0.98))
        let old = try #require(SubjectDetectionRequest(editor: editor, tracked: tracked, video: video))
        let request = try #require(SubjectDetectionRequest(editor: editor, tracked: tracked, video: video))
        var verifier = VideoPreviewSourceVerifier()
        let version = try verifier.verify(request.source)
        func stage(_ candidate: SubjectDetectionRequest) throws {
            try candidate.stage(box, version: version, editor: editor, tracked: tracked, video: video)
        }
        #expect(throws: ContractError.self) { try stage(old) }
        #expect(!editor.hasDrawing)
        try stage(request)
        #expect(editor.canSave && editor.saved.isEmpty)
        #expect(editor.edits == [ManualMaskEdit(operation: .add,
            shape: .box(from: MaskPoint(x: 0.25, y: 0.1), to: MaskPoint(x: 0.75, y: 0.4)))])
        #expect(SubjectDetectionRequest(editor: editor, tracked: tracked, video: video) == nil)
        #expect(throws: ContractError.self) { try stage(request) }
        editor.discardDraft()
        #expect(throws: ContractError.self) { try stage(request) }
        let prior = try #require(SubjectDetectionRequest(editor: editor, tracked: tracked, video: video))
        video.seek(2)
        await video.frameTask?.value
        #expect(throws: ContractError.self) { try stage(prior) }
        #expect(!editor.hasDrawing)
        #expect(try state.project(id: initial.id).revision == initial.revision)
    }
}
