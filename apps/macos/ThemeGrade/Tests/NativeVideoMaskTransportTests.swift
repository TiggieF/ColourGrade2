import Foundation
import SwiftUI
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
@testable import ThemeGrade

@MainActor
struct NativeVideoMaskTransportTests {
    @Test func videoTransportPreservesDrawingsUntilTheyAreSavedOrDiscarded() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                    subdirectory: "Fixtures"))
        let studio = Studio(root: root, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(fixture)
        await video.operation?.value
        await video.frameTask?.value
        try #require(video.readyForMaskDrawing, Comment(rawValue: video.issue ?? studio.error ?? "Video was not ready."))

        let drawing = VideoMaskEditor()
        let tracked = VideoTrackedMaskEditor()
        let transport = VideoWorkspaceTransport(video: video, drawing: drawing)
        var masksEnabled = false
        let mode = transport.masksBinding(Binding(get: { masksEnabled }, set: { masksEnabled = $0 }))
        video.previewMode = .split
        mode.wrappedValue = true
        #expect(masksEnabled && video.previewMode == .result)

        transport.seek(2)
        await video.frameTask?.value
        try #require(video.readyForMaskDrawing)
        let drawingFrame = try #require(video.manualMaskFrame)
        let nextFrame = try #require(video.manualMaskFrame(at: 3))
        let initialGeneration = video.focusGeneration
        let viewport = MaskViewRect(x: 0, y: 0,
                                    width: Double(drawingFrame.orientedWidth), height: Double(drawingFrame.orientedHeight))
        drawing.load(drawingFrame, from: video)
        let request = try #require(VideoMaskBoxRequest(editor: drawing, video: video))
        let rectangle = StillReferenceRectangle(150_000, 150_000, 650_000, 800_000)
        drawing.subtract = true
        #expect(throws: ContractError.self) { try drawing.addBox(rectangle, request: request, in: video) }
        #expect(drawing.edits.isEmpty)
        drawing.subtract = false
        try drawing.addBox(rectangle, request: request, in: video)
        #expect(throws: ContractError.self) { try drawing.addBox(rectangle, request: request, in: video) }
        try #require(drawing.canSave)
        let draft = drawing.edits

        #expect(!transport.canNavigate && !transport.canToggleMasks)
        #expect(transport.drawingNotice?.contains("Save or discard") == true)
        transport.seek(1)
        transport.seek(3)
        transport.play()
        mode.wrappedValue = false
        #expect(video.focusGeneration == initialGeneration && !video.playing && masksEnabled)
        #expect(video.manualMaskFrame == drawingFrame)
        drawing.load(masksEnabled && !video.playing ? video.manualMaskFrame : nil, from: video)
        #expect(drawing.frame == drawingFrame && drawing.edits == draft)

        drawing.save(in: video, tracked: tracked)
        await video.operation?.value
        try #require(!drawing.hasDrawing && drawing.saved.count == 1)
        #expect(transport.canNavigate && transport.canToggleMasks && transport.drawingNotice == nil)
        let state = try #require(studio.coordinator)
        let project = try #require(video.project)
        let saved = try #require(try state.manualMasks(projectID: project.id, frame: drawingFrame).first)
        #expect(saved.plane.coverage(at: MaskPoint(x: 0.4, y: 0.4)) == 1)
        #expect(saved.plane.coverage(at: MaskPoint(x: 0.8, y: 0.8)) == 0)

        drawing.appendVertex(MaskPoint(x: 0.25, y: 0.25), viewport: viewport)
        try #require(drawing.hasDrawing && drawing.edits.isEmpty && !drawing.canSave)
        transport.seek(nextFrame.sampleIndex)
        mode.wrappedValue = false
        #expect(!transport.canNavigate && !transport.canToggleMasks && masksEnabled)
        #expect(drawing.vertices.count == 1 && video.manualMaskFrame == drawingFrame)

        drawing.discardDraft()
        transport.seek(nextFrame.sampleIndex)
        await video.frameTask?.value
        drawing.load(video.manualMaskFrame, from: video)
        #expect(drawing.frame == nextFrame && video.sample == nextFrame.sampleIndex)
        mode.wrappedValue = false
        #expect(!masksEnabled && !drawing.hasDrawing)
        try state.verifyIntegrity()
    }
}
