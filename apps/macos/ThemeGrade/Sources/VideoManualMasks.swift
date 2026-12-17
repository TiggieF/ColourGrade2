import Foundation
import Observation
import ThemeGradeContracts
import SwiftUI
import ThemeGradeMasks
import ThemeGradePersistence
import ThemeGradePlanning

extension VideoStudio {
    var manualMaskFrame: ManualMaskFrame? { manualMaskFrame(at: sample) }

    func manualMaskFrame(at sample: Int) -> ManualMaskFrame? {
        guard canUseSource, let clip, studio.clip?.mappingID == clip.mappingID, let source, let sourceFrameIndexDigest,
              source.frameIndex.samples.indices.contains(sample) else { return nil }
        let frame = source.frameIndex.samples[sample]
        return ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: clip.sourceAssetID,
                               sourceMediaDigest: source.sha256, frameIndexDigest: sourceFrameIndexDigest,
                               orientation: source.orientation, orientedWidth: source.orientedWidth,
                               orientedHeight: source.orientedHeight, sampleIndex: frame.sampleIndex, pts: frame.pts)
    }

    var selectedTrackingFrames: Range<Int>? {
        guard rangeStartWasSet, let rangeEnd, rangeStart >= 0, rangeEnd <= frameCount,
              rangeEnd - rangeStart >= 2 else { return nil }
        return rangeStart..<rangeEnd
    }

    var readyForMaskDrawing: Bool {
        manualMaskFrame != nil && previewing != nil && !showingPreviousPreview && !displayedSourcePixels
            && !preparingPreview && !playing && operation == nil
    }
}

enum ManualMaskTool: String, CaseIterable {
    case box = "Box"
    case brush = "Brush"
    case polygon = "Polygon"
}

@MainActor
@Observable
final class VideoMaskEditor {
    var tool = ManualMaskTool.box
    var subtract = false
    var brushRadius = 0.05
    var featherRadius = 0.0 { didSet { recovery?.changed() } }
    var name = "" { didSet { recovery?.changed() } }
    private(set) var frame: ManualMaskFrame?
    private(set) var correction: ManualMaskCorrection? { didSet { recovery?.changed() } }
    private(set) var saved: [SavedManualMask] = []
    private(set) var overlay: CGImage?
    private(set) var error: String?
    private(set) var edits: [ManualMaskEdit] = [] { didSet { recovery?.changed() } }
    private(set) var vertices: [MaskPoint] = [] { didSet { recovery?.changed() } }
    @ObservationIgnored var subjectRequestID: UUID?
    /// Mirrors an unfinished drawing into the draft journal.
    @ObservationIgnored private(set) weak var recovery: DraftRecovery?
    private(set) var viewport: MaskViewRect?
    private var draftHasCoverage = false
    private var renderedFeatherRadius = 0.0

    var selectedID: UUID? {
        didSet { if edits.isEmpty { updateOverlay() } }
    }
    var selectedMask: SavedManualMask? { saved.first { $0.id == selectedID } }
    var hasDrawing: Bool { !edits.isEmpty || !vertices.isEmpty }
    var canSave: Bool { draftHasCoverage && vertices.isEmpty && renderedFeatherRadius == featherRadius }

    func load(_ nextFrame: ManualMaskFrame?, from video: VideoStudio, force: Bool = false) {
        recovery = video.studio.drafts
        recovery?.maskEditor = self
        guard force || frame != nextFrame else { return }
        frame = nextFrame
        saved = []
        discardDraft()
        selectedID = nil
        error = nil
        guard let nextFrame, let project = video.project, let store = video.studio.coordinator else { return }
        do {
            saved = try store.manualMasks(projectID: project.id, frame: nextFrame)
            selectedID = saved.first?.id
        } catch {
            self.error = error.localizedDescription
        }
        if let restored = video.pendingMaskDrawing, restored.frame == nextFrame {
            do {
                try adopt(restored.values)
                video.pendingMaskDrawing = nil
                video.status = "Restored the unsaved mask drawing. Save or discard it."
            } catch {
                self.error = "The restored mask drawing could not be read."
            }
        }
    }

    /// Continues a drawing restored from the draft journal. It stays unsaved until Save Mask.
    private func adopt(_ drawing: DraftJournalEntry.Mask) throws {
        let restored = (edits: try drawing.edits(), vertices: try drawing.vertices(), viewport: try drawing.maskViewport())
        selectedID = nil
        correction = drawing.correction
        name = drawing.name
        featherRadius = drawing.featherRadius
        viewport = restored.viewport
        vertices = restored.vertices
        edits = restored.edits
        updateOverlay()
    }

    func add(_ shape: ManualMaskShape, viewport: MaskViewRect) {
        subjectRequestID = nil
        let operation: ManualMaskOperation = subtract ? .subtract : .add
        let next = edits + [ManualMaskEdit(operation: operation, shape: shape)]
        do {
            let plane = try rasterize(next)
            self.viewport = viewport
            edits = next
            updateDraftOverlay(plane)
            error = nil
        } catch MaskRasterError.resourceLimit {
            self.error = "This mask has too many drawing points. Undo a stroke or simplify the shape."
        } catch MaskRasterError.invalidShape {
            self.error = "Draw a valid shape within the frame."
        } catch {
            self.error = error.localizedDescription
        }
    }

    func addBox(_ rectangle: StillReferenceRectangle, request: VideoMaskBoxRequest, in video: VideoStudio) throws {
        guard request.matches(self, video: video), rectangle.isValid else {
            throw ContractError.invalid("The frame or mask changed. Open the box editor again.")
        }
        let scale = Double(StillReferenceRectangle.maximum)
        let start = MaskPoint(x: Double(rectangle.minX) / scale, y: Double(rectangle.minY) / scale)
        let end = MaskPoint(x: Double(rectangle.maxX) / scale, y: Double(rectangle.maxY) / scale)
        let viewport = MaskViewRect(x: 0, y: 0, width: Double(request.frame.orientedWidth),
                                    height: Double(request.frame.orientedHeight))
        add(.box(from: start, to: end), viewport: viewport)
        if let error { throw ContractError.invalid(error) }
    }

    func appendVertex(_ vertex: MaskPoint, viewport: MaskViewRect) {
        subjectRequestID = nil
        if vertices.last != vertex && vertices.count < 128 {
            vertices.append(vertex)
            self.viewport = viewport
        }
    }

    func closePolygon() {
        guard let viewport, vertices.count >= 3 else { return }
        let polygon = vertices
        vertices = []
        add(.polygon(vertices: polygon), viewport: viewport)
        if error != nil { vertices = polygon }
    }

    func clearVertices() { vertices = [] }

    func undoStroke() {
        if !vertices.isEmpty {
            vertices.removeLast()
            return
        }
        if !edits.isEmpty {
            edits.removeLast()
            updateOverlay()
        }
    }

    func beginCorrection(_ revision: TrackedMaskReviewRevision, at frame: ManualMaskFrame) {
        guard self.frame == frame, revision.sample(at: frame) != nil, !hasDrawing else { return }
        discardDraft()
        selectedID = nil
        correction = ManualMaskCorrection(regionID: revision.regionID, priorManifestDigest: revision.manifestDigest)
        name = revision.label
    }

    func discardDraft() {
        subjectRequestID = nil
        correction = nil
        name = ""
        edits = []
        vertices = []
        viewport = nil
        featherRadius = 0
        error = nil
        updateOverlay()
    }

    func updateOverlay() {
        if edits.isEmpty {
            draftHasCoverage = false
            overlay = selectedMask.flatMap { Self.overlayImage($0.plane.littleEndianBytes, size: $0.plane.size) }
            return
        }
        do {
            updateDraftOverlay(try rasterize(edits))
            error = nil
        } catch {
            overlay = nil
            draftHasCoverage = false
            self.error = error.localizedDescription
        }
    }

    func save(in video: VideoStudio, tracked: VideoTrackedMaskEditor) {
        guard canSave, video.readyForMaskDrawing, let frame, video.manualMaskFrame == frame,
              let viewport, let project = video.project, let sourceURL = video.source?.url,
              let store = video.studio.coordinator else { return }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Region \(saved.count + 1)" : name
        let edits = edits
        let correction = correction
        let feather = featherRadius
        let previewGeneration = video.focusGeneration
        video.launchOperation(status: "Saving manual mask…") { video, operation in
            try video.checkOperation(operation)
            guard video.manualMaskFrame == frame, video.focusGeneration == previewGeneration else { return }
            _ = try store.saveManualMask(projectID: project.id, expectedRevision: project.revision, frame: frame,
                                         label: label, edits: edits, viewport: viewport, featherRadius: feather,
                                         correction: correction, previewSourceURL: sourceURL)
            try video.studio.refreshProject(choose: frame.clipID)
            self.load(frame, from: video, force: true)
            if let correction {
                self.selectedID = correction.regionID
                tracked.select(nil, in: video)
                video.status = "Saved a proposed correction anchor on frame \(frame.sampleIndex + 1)."
            } else {
                video.status = "Saved a proposed mask on frame \(frame.sampleIndex + 1)."
            }
        }
    }

    func approve(in video: VideoStudio) {
        guard !hasDrawing, video.readyForMaskDrawing, let frame, video.manualMaskFrame == frame,
              let mask = selectedMask, mask.reviewState == .proposed, let project = video.project,
              let sourceURL = video.source?.url, let store = video.studio.coordinator else { return }
        let previewGeneration = video.focusGeneration
        video.launchOperation(status: "Approving mask…") { video, operation in
            try video.checkOperation(operation)
            guard video.manualMaskFrame == frame, video.focusGeneration == previewGeneration,
                  self.selectedMask?.manifestDigest == mask.manifestDigest, !self.hasDrawing else { return }
            _ = try store.reviewMaskRevision(projectID: project.id, expectedRevision: project.revision, frame: frame,
                regionID: mask.id, priorManifestDigest: mask.manifestDigest, sourceRange: mask.sourceRange,
                previewSourceURL: sourceURL)
            self.load(frame, from: video, force: true)
            self.selectedID = mask.id
            video.status = "Approved the mask on frame \(frame.sampleIndex + 1)."
        }
    }

    func track(in video: VideoStudio, tracked: VideoTrackedMaskEditor, worker suppliedWorker: WorkerClient? = nil,
               chunkFrameLimit: Int = 7_200) {
        guard !hasDrawing, video.readyForMaskDrawing, let frame, video.manualMaskFrame == frame,
              let mask = selectedMask, mask.reviewState == .approved, mask.featherRadius == 0,
              let source = video.source, let project = video.project, let clip = video.studio.clip,
              let state = video.studio.coordinator, let worker = suppliedWorker ?? video.studio.worker,
              worker.hasMaskTrackingRuntime else { return }
        do {
            let index = source.frameIndex
            let range: RationalRange
            let frames: Range<Int>
            let otherAnchors: [String]
            if mask.correction != nil {
                let plan = try state.planMaskRetrack(projectID: project.id, frame: frame, regionID: mask.id,
                                                    approvedAnchorDigest: mask.manifestDigest)
                range = plan.sourceRange
                otherAnchors = plan.additionalAnchorManifestDigests
                guard let first = index.samples.firstIndex(where: { $0.pts == range.start }),
                      let end = try range.end == RationalTime(index.coverage.end) ? index.samples.count
                        : index.samples.firstIndex(where: { $0.pts == range.end }), first < end else {
                    throw MaskBundleError.invalidReview
                }
                frames = first..<end
            } else {
                guard let selected = video.selectedTrackingFrames else { return }
                frames = selected
                let end = try frames.upperBound == index.samples.count ? RationalTime(index.coverage.end)
                    : index.samples[frames.upperBound].pts
                range = try RationalRange(start: index.samples[frames.lowerBound].pts, end: end)
                otherAnchors = []
            }
            guard frames.contains(frame.sampleIndex),
                  !video.cuts.contains(where: { frames.lowerBound < $0 && $0 < frames.upperBound }) else {
                throw MaskBundleError.invalidReview
            }
            let request = VideoMaskTracking.Request(projectID: project.id, expectedRevision: project.revision,
                clip: clip, anchor: frame, regionID: mask.id, priorManifestDigest: mask.manifestDigest,
                sourceRange: range, revisionID: UUIDv7.make(), additionalAnchorManifestDigests: otherAnchors)
            video.issue = nil
            video.launchOperation(status: "Tracking frames \(frames.lowerBound + 1)–\(frames.upperBound)…") { video, operation in
                let chunks: [SavedTrackedMask]
                do {
                    chunks = try await VideoMaskTracking.run(request, state: state, worker: worker, chunkFrameLimit: chunkFrameLimit)
                    try video.checkOperation(operation)
                } catch {
                    if let current = video.manualMaskFrame, video.project?.id == project.id,
                       current.clipID == frame.clipID, current.mappingID == frame.mappingID,
                       current.sourceAssetID == frame.sourceAssetID, current.sourceMediaDigest == frame.sourceMediaDigest,
                       current.frameIndexDigest == frame.frameIndexDigest {
                        // Earlier chunks may have committed before a continuation stopped.
                        tracked.load(in: video, force: true)
                    }
                    throw error
                }
                tracked.load(in: video, force: true)
                tracked.select(chunks.first { $0.priorManifestDigest == request.priorManifestDigest }?.revisionID, in: video)
                let spanCount = chunks.reduce(0) { $0 + $1.reviewSpans.count }
                if chunks.count > 1 {
                    video.status = "Saved \(chunks.count) tracking chunks for frames \(frames.lowerBound + 1)–\(frames.upperBound) · \(spanCount) review \(spanCount == 1 ? "span" : "spans")."
                } else if spanCount == 0 {
                    video.status = "Saved tracked proposal for frames \(frames.lowerBound + 1)–\(frames.upperBound)."
                } else {
                    video.status = "Saved tracked mask for frames \(frames.lowerBound + 1)–\(frames.upperBound) · \(spanCount) review \(spanCount == 1 ? "span" : "spans")."
                }
            }
        } catch { video.issue = error.localizedDescription }
    }

    private func rasterize(_ edits: [ManualMaskEdit]) throws -> MaskPlane {
        guard let frame else { throw MaskRasterError.invalidSampleIndex }
        let size = try MaskRasterSize(orientedSourceWidth: frame.orientedWidth, orientedSourceHeight: frame.orientedHeight)
        return try ManualMaskAnchor(sampleIndex: frame.sampleIndex, edits: edits).rasterize(size: size, featherRadius: featherRadius)
    }

    private func updateDraftOverlay(_ plane: MaskPlane) {
        let bytes = plane.littleEndianBytes
        draftHasCoverage = bytes.contains { $0 != 0 }
        renderedFeatherRadius = featherRadius
        overlay = Self.overlayImage(bytes, size: plane.size)
    }

    static func overlayImage(_ coverage: Data, size: MaskRasterSize) -> CGImage? {
        var rgba = Data(count: coverage.count * 2)
        coverage.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            rgba.withUnsafeMutableBytes { (pixels: UnsafeMutableRawBufferPointer) in
                for offset in stride(from: 0, to: bytes.count, by: 2) {
                    let u16 = Int(bytes[offset]) + 256 * Int(bytes[offset + 1])
                    let alpha = UInt8((u16 * 140 + 32767) / 65535)
                    let pixel = offset * 2
                    pixels[pixel] = alpha
                    pixels[pixel + 1] = alpha / 3
                    pixels[pixel + 3] = alpha
                }
            }
        }
        guard let provider = CGDataProvider(data: rgba as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: size.width, height: size.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: size.width * 4, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

@MainActor
struct VideoMaskBoxRequest: Identifiable {
    let id = UUID()
    let frame: ManualMaskFrame
    let image: CGImage
    let subtract: Bool
    private let project: ProjectRecord
    private let generation: UUID
    private let correction: ManualMaskCorrection?
    private let edits: [ManualMaskEdit]

    init?(editor: VideoMaskEditor, video: VideoStudio) {
        guard editor.tool == .box, editor.vertices.isEmpty, video.readyForMaskDrawing,
              let frame = video.manualMaskFrame, editor.frame == frame,
              let project = video.project, let image = video.sourceFrameImage else { return nil }
        self.frame = frame
        self.image = image
        self.project = project
        generation = video.focusGeneration
        subtract = editor.subtract
        correction = editor.correction
        edits = editor.edits
    }

    func matches(_ editor: VideoMaskEditor, video: VideoStudio) -> Bool {
        video.readyForMaskDrawing && video.manualMaskFrame == frame && editor.frame == frame &&
            video.project == project && video.focusGeneration == generation && video.sourceFrameImage === image &&
            editor.tool == .box && editor.vertices.isEmpty && editor.subtract == subtract &&
            editor.correction == correction && editor.edits == edits
    }
}

struct VideoMaskControls: View {
    @Bindable var editor: VideoMaskEditor
    let tracked: VideoTrackedMaskEditor
    let video: VideoStudio
    @State private var boxRequest: VideoMaskBoxRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(editor.correction == nil ? "Subject masks" : "Correction Anchor").font(.headline)
            if editor.correction == nil && !editor.hasDrawing {
                SubjectDetectionButton(editor: editor, tracked: tracked, video: video)
            }
            if editor.correction != nil {
                Text("Draw the corrected region on this frame.").font(.caption)
                if !editor.hasDrawing { Button("Cancel Correction") { editor.discardDraft() } }
            }
            if editor.correction == nil && !editor.saved.isEmpty {
                Picker("Saved mask", selection: $editor.selectedID) {
                    Text("Hidden").tag(UUID?.none)
                    ForEach(editor.saved) { mask in Text(mask.label).tag(Optional(mask.id)) }
                }
                .disabled(editor.hasDrawing)
            }
            if editor.correction == nil, !editor.hasDrawing, let mask = editor.selectedMask, let frame = editor.frame {
                let state = mask.reviewState == .approved ? "Approved" : "Proposed"
                Text("\(state) · Frame \(frame.sampleIndex + 1)").font(.caption).foregroundStyle(Desk.muted)
                if mask.reviewState == .proposed {
                    Button("Approve Mask on This Frame") { editor.approve(in: video) }
                        .disabled(!video.readyForMaskDrawing || video.manualMaskFrame != frame)
                } else {
                    trackingControls(mask: mask, frame: frame)
                }
            }
            Picker("Drawing tool", selection: $editor.tool) {
                ForEach(ManualMaskTool.allCases, id: \.self) { tool in Text(tool.rawValue).tag(tool) }
            }
            .pickerStyle(.segmented)
            .onChange(of: editor.tool) { editor.clearVertices() }
            Toggle("Subtract coverage", isOn: $editor.subtract)
            if editor.tool == .box {
                Button("Set Box with Edge Controls…") { boxRequest = VideoMaskBoxRequest(editor: editor, video: video) }
                    .disabled(VideoMaskBoxRequest(editor: editor, video: video) == nil)
            }
            if editor.tool == .brush {
                Slider(value: $editor.brushRadius, in: 0.01...0.2) { Text("Brush size") }
                    .accessibilityValue("\(Int((editor.brushRadius * 100).rounded()))% radius")
            }
            if editor.tool == .polygon {
                Text("Click the frame to place vertices.").font(.caption).foregroundStyle(Desk.muted)
                Button("Close Polygon") { editor.closePolygon() }
                    .disabled(editor.vertices.count < 3 || !video.readyForMaskDrawing)
            }
            if editor.hasDrawing {
                if editor.correction == nil {
                    Menu("Name by subject") {
                        ForEach(ProtectionSubject.allCases, id: \.self) { subject in
                            Button(subject.rawValue) { editor.name = subject.rawValue }
                        }
                    }
                    TextField("Region name", text: $editor.name)
                    Slider(value: $editor.featherRadius, in: 0...32, step: 1) { Text("Feather") }
                        .accessibilityValue("\(Int(editor.featherRadius)) mask pixels")
                        .task(id: editor.featherRadius) {
                            try? await Task.sleep(for: .milliseconds(120))
                            if !Task.isCancelled { editor.updateOverlay() }
                        }
                }
                HStack {
                    Button("Undo Stroke") { editor.undoStroke() }
                    Button("Discard") { editor.discardDraft() }
                }
                Button(editor.correction == nil ? "Save Mask" : "Save Correction Anchor") {
                    editor.save(in: video, tracked: tracked)
                }.buttonStyle(.borderedProminent)
                    .disabled(!editor.canSave || !video.readyForMaskDrawing)
            }
            if let error = editor.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .sheet(item: $boxRequest) { request in
            StillReferenceRegionPicker(image: request.image,
                title: request.subtract ? "Subtract from the mask" : "Add to the mask",
                protecting: false, initial: nil, confirmLabel: request.subtract ? "Subtract Box" : "Add Box") {
                    try editor.addBox($0, request: request, in: video)
            }
        }
    }

    @ViewBuilder
    private func trackingControls(mask: SavedManualMask, frame: ManualMaskFrame) -> some View {
        if mask.featherRadius != 0 {
            Text("Tracking requires an approved mask with zero feather.")
                .font(.caption).foregroundStyle(Desk.muted)
        } else if video.studio.worker?.hasMaskTrackingRuntime != true {
            Text("Tracking needs the analysis tools, which are missing from this copy of ThemeGrade.")
                .font(.caption).foregroundStyle(Desk.muted)
        } else if mask.correction != nil {
            Button("Retrack Around Approved Anchor") { editor.track(in: video, tracked: tracked) }
                .disabled(!video.readyForMaskDrawing || video.manualMaskFrame != frame)
        } else if let frames = video.selectedTrackingFrames {
            let includesAnchor = frames.contains(frame.sampleIndex)
            let crossesCut = video.cuts.contains { frames.lowerBound < $0 && $0 < frames.upperBound }
            Button("Track Frames \(frames.lowerBound + 1)–\(frames.upperBound)") { editor.track(in: video, tracked: tracked) }
                .disabled(!video.readyForMaskDrawing || video.manualMaskFrame != frame || !includesAnchor || crossesCut)
            if !includesAnchor || crossesCut {
                Text("Choose a range in one shot that includes the approved frame.")
                    .font(.caption).foregroundStyle(Desk.muted)
            }
        } else {
            Text("Use Set In and Set Out to select at least two frames, then return to the approved frame.")
                .font(.caption).foregroundStyle(Desk.muted)
        }
    }
}

struct VideoMaskPreview: View {
    let image: CGImage
    let frame: ManualMaskFrame
    let editor: VideoMaskEditor
    let overlay: CGImage?
    let acceptsDrawing: Bool
    @State private var stroke: [MaskPoint] = []

    var body: some View {
        GeometryReader { layout in
            let viewport = MaskViewRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
            if let mapping = try? MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: frame.orientedWidth,
                                                     orientedSourceHeight: frame.orientedHeight) {
                ZStack {
                    place(image, in: mapping.displayBounds)
                    if acceptsDrawing || editor.frame == frame {
                        if let overlay { place(overlay, in: mapping.displayBounds) }
                        trace(in: mapping.displayBounds)
                    }
                    if acceptsDrawing {
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .gesture(draw(using: mapping, viewport: viewport))
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .onChange(of: frame) { stroke = [] }
        .onChange(of: editor.tool) { stroke = [] }
        .onChange(of: acceptsDrawing) { if !acceptsDrawing { stroke = [] } }
        .accessibilityLabel("Source frame and mask overlay")
    }

    private func place(_ image: CGImage, in bounds: MaskViewRect) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .frame(width: bounds.width, height: bounds.height)
            .position(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
            .allowsHitTesting(false)
    }

    private func trace(in bounds: MaskViewRect) -> some View {
        func display(_ point: MaskPoint) -> CGPoint {
            CGPoint(x: bounds.x + point.x * bounds.width, y: bounds.y + point.y * bounds.height)
        }
        let points = editor.tool == .polygon ? editor.vertices : stroke
        let color: Color = editor.subtract ? .white : .orange
        var path = Path()
        if let first = points.first {
            let start = display(first)
            if editor.tool == .box, let last = points.last {
                let end = display(last)
                path.addRect(CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                    width: abs(end.x - start.x), height: abs(end.y - start.y)))
            } else {
                path.move(to: start)
                if points.count == 1 { path.addLine(to: CGPoint(x: start.x + 0.01, y: start.y)) }
                for point in points.dropFirst() { path.addLine(to: display(point)) }
            }
        }
        let width = editor.tool == .brush ? editor.brushRadius * 2 * min(bounds.width, bounds.height) : 2
        return path.stroke(color.opacity(editor.tool == .brush ? 0.55 : 1),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            .mask {
                Rectangle().frame(width: bounds.width, height: bounds.height)
                    .position(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
            }
            .allowsHitTesting(false)
    }

    private func draw(using mapping: MaskPreviewMapping, viewport: MaskViewRect) -> some Gesture {
        let sourcePoint = { (point: CGPoint) in mapping.sourcePoint(at: MaskPoint(x: point.x, y: point.y)) }
        return DragGesture(minimumDistance: 0)
            .onChanged { event in
                guard editor.tool != .polygon, let start = sourcePoint(event.startLocation) else { return }
                if stroke.isEmpty { stroke.append(start) }
                guard let next = sourcePoint(event.location), next != stroke.last else { return }
                if editor.tool == .box {
                    stroke = [start, next]
                } else if stroke.count < 512 {
                    stroke.append(next)
                }
            }
            .onEnded { event in
                defer { stroke = [] }
                guard acceptsDrawing, let start = sourcePoint(event.startLocation),
                      let end = sourcePoint(event.location) else { return }
                switch editor.tool {
                case .box:
                    if start.x != end.x, start.y != end.y { editor.add(.box(from: start, to: end), viewport: viewport) }
                case .brush:
                    if stroke.isEmpty { stroke = [start] }
                    if stroke.last != end, stroke.count < 512 { stroke.append(end) }
                    editor.add(.brush(points: stroke, radius: editor.brushRadius), viewport: viewport)
                case .polygon:
                    if hypot(event.translation.width, event.translation.height) < 4 {
                        editor.appendVertex(end, viewport: viewport)
                    }
                }
            }
    }
}
