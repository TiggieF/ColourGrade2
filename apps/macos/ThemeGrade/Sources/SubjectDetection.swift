import Foundation
import Vision
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

/// Detections live only for this preview. They identify rectangles, never people.
struct SubjectCandidate: Sendable, Equatable {
    enum Kind: String, Sendable { case face = "Face", person = "Person", text = "Text or logo" }
    let kind: Kind
    let bounds: StillReferenceRectangle
    let confidence: Float

    /// Vision returns normalised bottom-left coordinates on the already
    /// oriented image. The editor uses top-left millionths of the source.
    init?(kind: Kind, visionBox box: CGRect, confidence: Float) {
        let values = [box.origin.x, box.origin.y, box.width, box.height, box.maxX, box.maxY]
        guard (0.5...1).contains(confidence), values.allSatisfy(\.isFinite),
              box.width > 0, box.height > 0 else { return nil }
        let visible = box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !visible.isNull, visible.width >= 0.01, visible.height >= 0.01,
              visible.width * visible.height >= box.width * box.height * 0.5 else { return nil }
        func ppm(_ value: CGFloat) -> Int {
            Int((value * CGFloat(StillReferenceRectangle.maximum)).rounded())
        }
        let rect = StillReferenceRectangle(ppm(visible.minX), ppm(1 - visible.maxY),
                                           ppm(visible.maxX), ppm(1 - visible.minY))
        guard rect.isValid else { return nil }
        self.kind = kind
        self.bounds = rect
        self.confidence = confidence
    }

    static func find(in image: CGImage) throws -> [Self] {
        try Task.checkCancellation()
        let faces = VNDetectFaceRectanglesRequest()
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform([faces, people])
        try Task.checkCancellation()
        let faceBoxes = (faces.results ?? []).compactMap {
            Self(kind: .face, visionBox: $0.boundingBox, confidence: $0.confidence)
        }
        let personBoxes = (people.results ?? []).compactMap {
            Self(kind: .person, visionBox: $0.boundingBox, confidence: $0.confidence)
        }
        // Keep the picker bounded and allow both head and body on a busy frame.
        func best(_ boxes: [Self]) -> [Self] {
            Array(boxes.sorted { $0.confidence > $1.confidence }.prefix(10))
                .sorted { $0.bounds.minX < $1.bounds.minX }
        }
        return best(faceBoxes) + best(personBoxes)
    }
}

@MainActor
struct SubjectDetectionRequest: Identifiable {
    let id = UUID()
    let frame: ManualMaskFrame
    let image: CGImage
    let source: VideoSource
    private let project: ProjectRecord
    private let generation: UUID
    private let manual: UUID?
    private let tracking: UUID?
    private let tool: ManualMaskTool
    private let subtract: Bool
    private let feather: Double
    private let name: String

    init?(editor: VideoMaskEditor, tracked: VideoTrackedMaskEditor, video: VideoStudio) {
        guard video.readyForMaskDrawing, !video.hasDraftControls, !editor.hasDrawing,
              editor.correction == nil, let frame = video.manualMaskFrame, editor.frame == frame,
              let project = video.project, let image = video.sourceFrameImage, let source = video.source,
              source.sha256 == frame.sourceMediaDigest else { return nil }
        self.frame = frame
        self.image = image
        self.source = source
        self.project = project
        generation = video.focusGeneration
        manual = editor.selectedID
        tracking = tracked.selectedID
        tool = editor.tool
        subtract = editor.subtract
        feather = editor.featherRadius
        name = editor.name
        editor.subjectRequestID = id
    }

    func stage(_ suggestion: SubjectCandidate, version: VideoSourceVersion, editor: VideoMaskEditor,
               tracked: VideoTrackedMaskEditor, video: VideoStudio) throws {
        guard editor.subjectRequestID == id, video.readyForMaskDrawing, !video.hasDraftControls,
              video.manualMaskFrame == frame, video.project == project, video.focusGeneration == generation,
              video.sourceFrameImage === image, video.source?.url == source.url, editor.frame == frame,
              editor.selectedID == manual, tracked.selectedID == tracking, !editor.hasDrawing,
              editor.correction == nil, editor.tool == tool, editor.subtract == subtract,
              editor.featherRadius == feather, editor.name == name,
              let store = video.studio.coordinator, try store.project(id: project.id).revision == project.revision else {
            throw ContractError.invalid("The frame or mask changed. Find subjects again on the current frame.")
        }
        try version.checkCurrent()
        let scale = Double(StillReferenceRectangle.maximum)
        let box = suggestion.bounds
        let start = MaskPoint(x: Double(box.minX) / scale, y: Double(box.minY) / scale)
        let end = MaskPoint(x: Double(box.maxX) / scale, y: Double(box.maxY) / scale)
        let view = MaskViewRect(x: 0, y: 0, width: Double(frame.orientedWidth), height: Double(frame.orientedHeight))
        editor.tool = .box
        editor.subtract = false
        editor.featherRadius = 0
        editor.add(.box(from: start, to: end), viewport: view)
        guard editor.canSave else {
            let error = editor.error ?? "The detected area is too small. Draw a larger box."
            editor.discardDraft()
            editor.tool = tool
            editor.subtract = subtract
            editor.featherRadius = feather
            editor.name = name
            throw ContractError.invalid(error)
        }
        tracked.select(nil, in: video)
        editor.selectedID = nil
        editor.name = "\(suggestion.kind.rawValue) \(editor.saved.count + 1)"
        video.status = "Check the draft. Save and approve it before tracking."
    }
}
