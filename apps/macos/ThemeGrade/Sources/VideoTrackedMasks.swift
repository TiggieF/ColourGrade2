import AVFoundation
import Foundation
import Observation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence

@MainActor
@Observable
final class VideoTrackedMaskEditor {
    private struct Occurrence: Equatable {
        let project: UUID
        let clip: UUID
        let mapping: UUID
        let source: String
        let index: String
    }

    private var occurrence: Occurrence?
    private var renderedFrame: ManualMaskFrame?
    private var renderedRevision: UUID?
    private var image: CGImage?
    private(set) var revisions: [TrackedMaskReviewRevision] = []
    private(set) var selectedID: UUID?
    private(set) var selection: Range<Int>?
    private(set) var assemblySelection: Set<UUID> = []
    private(set) var error: String?

    var selected: TrackedMaskReviewRevision? { revisions.first { $0.id == selectedID } }

    var assemblyCandidates: [TrackedMaskReviewRevision] {
        guard let selected else { return [] }
        return revisions.filter {
            $0.bundle.maskTrackID == selected.bundle.maskTrackID && $0.regionID == selected.regionID
                && $0.bundle.reviewState == .approved && !$0.isAssembly
        }.sorted { ($0.frameRange.lowerBound, $0.manifestDigest) < ($1.frameRange.lowerBound, $1.manifestDigest) }
    }

    var assemblyChunks: [TrackedMaskReviewRevision] {
        assemblyCandidates.filter { assemblySelection.contains($0.id) }
    }

    func selectChunk(_ id: UUID, included: Bool) {
        if included { assemblySelection.insert(id) }
        else { assemblySelection.remove(id) }
    }

    func load(in video: VideoStudio, force: Bool = false) {
        guard let frame = video.manualMaskFrame, let project = video.project, let store = video.studio.coordinator else {
            occurrence = nil
            revisions = []
            select(nil, in: video)
            return
        }
        let next = Occurrence(project: project.id, clip: frame.clipID, mapping: frame.mappingID,
                              source: frame.sourceMediaDigest, index: frame.frameIndexDigest)
        if force || occurrence != next {
            let changed = occurrence != next
            do {
                revisions = try store.trackedMasks(projectID: project.id, frame: frame)
                occurrence = next
                if changed || selectedID != nil && selected == nil { select(nil, in: video) }
                assemblySelection.formIntersection(assemblyCandidates.map(\.id))
            } catch {
                occurrence = nil
                revisions = []
                select(nil, in: video)
                self.error = error.localizedDescription
                return
            }
        }
        render(at: frame, read: store.artifact)
    }

    func select(_ id: UUID?, in video: VideoStudio) {
        let previousTrack = selected?.bundle.maskTrackID
        selectedID = id
        if id == nil || previousTrack != selected?.bundle.maskTrackID { assemblySelection = [] }
        selection = selected?.frameRange
        image = nil
        renderedRevision = nil
        error = nil
        if let selected, !selected.frameRange.contains(video.sample) { video.seek(selected.frameRange.lowerBound) }
        if let frame = video.manualMaskFrame, let store = video.studio.coordinator {
            render(at: frame, read: store.artifact)
        }
    }

    func overlay(at frame: ManualMaskFrame) -> CGImage? {
        guard renderedFrame == frame, renderedRevision == selectedID else { return nil }
        return image
    }

    func setIn(at frame: Int) {
        guard let selected, selected.frameRange.contains(frame) else { return }
        let end = max(frame + 1, selection?.upperBound ?? frame + 1)
        selection = frame..<end
    }

    func setOut(at frame: Int) {
        guard let selected, selected.frameRange.contains(frame) else { return }
        let start = min(frame, selection?.lowerBound ?? frame)
        selection = start..<(frame + 1)
    }

    func selectSpan(_ span: TrackedMaskReviewSpan, in video: VideoStudio) {
        selection = span.frames
        video.seek(span.frames.lowerBound)
    }

    func approve(in video: VideoStudio, markInvisible: Bool = false) {
        guard let selected, let selection, let frame = video.manualMaskFrame(at: selection.lowerBound),
              let playhead = video.manualMaskFrame, selected.sample(at: playhead) != nil,
              selected.bundle.reviewState != .approved, markInvisible || selected.canApprove(selection),
              video.readyForMaskDrawing, let project = video.project, let store = video.studio.coordinator,
              let sourceURL = video.source?.url else { return }
        do {
            let range = try selected.sourceRange(for: selection)
            let generation = video.focusGeneration
            video.launchOperation(status: markInvisible ? "Marking tracked frames invisible…" : "Approving tracked frames…") { video, operation in
                try video.checkOperation(operation)
                guard video.focusGeneration == generation, self.selectedID == selected.id,
                      self.selection == selection else { return }
                let saved = try store.reviewMaskRevision(projectID: project.id, expectedRevision: project.revision,
                    frame: frame, regionID: selected.regionID, priorManifestDigest: selected.manifestDigest,
                    sourceRange: range, markInvisible: markInvisible, previewSourceURL: sourceURL)
                self.load(in: video, force: true)
                self.select(saved.maskRevisionID, in: video)
                video.status = "\(markInvisible ? "Marked invisible" : "Approved") · \(Self.frameLabel(selection))."
            }
        } catch { self.error = error.localizedDescription }
    }

    func assemble(in video: VideoStudio) {
        let chunks = assemblyChunks
        guard chunks.count >= 2, let first = chunks.first, let frame = video.manualMaskFrame,
              video.readyForMaskDrawing, let project = video.project, let store = video.studio.coordinator,
              let sourceURL = video.source?.url else { return }
        let generation = video.focusGeneration
        let digests = chunks.map(\.manifestDigest)
        video.launchOperation(status: "Assembling approved chunks…") { video, operation in
            try video.checkOperation(operation)
            guard video.focusGeneration == generation, self.assemblyChunks.map(\.manifestDigest) == digests else { return }
            let coordinator = VideoMaskTracking.TrackingStore(state: store)
            let work = Task.detached(priority: .userInitiated) {
                try coordinator.state.assembleApprovedMaskChunks(projectID: project.id, expectedRevision: project.revision, frame: frame,
                    regionID: first.regionID, manifestDigests: digests, previewSourceURL: sourceURL)
            }
            let saved = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try video.checkOperation(operation)
            guard video.focusGeneration == generation else { return }
            self.assemblySelection = []
            self.load(in: video, force: true)
            self.select(saved.maskRevisionID, in: video)
            if let frames = self.selected?.frameRange {
                video.status = "Approved Assembly · \(Self.frameLabel(frames))."
            }
        }
    }

    static func frameLabel(_ frames: Range<Int>) -> String {
        frames.count == 1 ? "Frame \(frames.upperBound)" : "Frames \(frames.lowerBound + 1)–\(frames.upperBound)"
    }

    static func timeLabel(_ range: RationalRange) -> String {
        let start = CMTimeGetSeconds(CMTime(value: range.start.ticks, timescale: range.start.timescale))
        let end = CMTimeGetSeconds(CMTime(value: range.end.ticks, timescale: range.end.timescale))
        return String(format: "%.3f–%.3f s", start, end)
    }

    static func stateLabel(_ state: MaskBundle.ReviewState) -> String {
        switch state {
        case .proposed: "Proposed"
        case .needsReview: "Needs Review"
        case .approved: "Approved"
        case .rejected: "Rejected"
        }
    }

    private func render(at frame: ManualMaskFrame, read: (String) throws -> Data) {
        renderedFrame = frame
        renderedRevision = selectedID
        image = nil
        error = nil
        do {
            if let plane = try selected?.coverage(at: frame, read: read) {
                image = VideoMaskEditor.overlayImage(plane.littleEndianBytes, size: plane.size)
            }
        } catch { self.error = error.localizedDescription }
    }
}

struct VideoTrackedMaskControls: View {
    let editor: VideoTrackedMaskEditor
    let drawing: VideoMaskEditor
    let video: VideoStudio

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !editor.revisions.isEmpty && drawing.correction == nil {
                Picker("Tracked revision", selection: Binding(get: { editor.selectedID }, set: { editor.select($0, in: video) })) {
                    Text("Hidden").tag(UUID?.none)
                    ForEach(editor.revisions) { revision in
                        Text("\(revision.label) · \(VideoTrackedMaskEditor.frameLabel(revision.frameRange)) · \(revision.isAssembly ? "Approved Assembly" : VideoTrackedMaskEditor.stateLabel(revision.bundle.reviewState)) · \(revision.manifestDigest.prefix(6))")
                            .tag(Optional(revision.id))
                    }
                }
                .disabled(drawing.hasDrawing || video.operation != nil || video.playing)
            }
            if let revision = editor.selected, drawing.correction == nil {
                review(revision)
                if editor.assemblyCandidates.count >= 2 { assemblyControls }
            }
            if let error = editor.error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }

    private var assemblyControls: some View {
        DisclosureGroup("Assemble Approved Chunks") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Select reviewed chunks that share one matching frame at each boundary.")
                    .font(.caption).foregroundStyle(Desk.muted)
                ForEach(editor.assemblyCandidates) { chunk in
                    Toggle(isOn: Binding(get: { editor.assemblySelection.contains(chunk.id) },
                                         set: { editor.selectChunk(chunk.id, included: $0) })) {
                        Text("\(VideoTrackedMaskEditor.frameLabel(chunk.frameRange)) · \(VideoTrackedMaskEditor.timeLabel(chunk.sourceRange)) · \(chunk.manifestDigest.prefix(6))")
                    }
                }
                Button("Assemble Selected Chunks") { editor.assemble(in: video) }
                    .disabled(editor.assemblyChunks.count < 2 || !video.readyForMaskDrawing || editor.error != nil)
            }
            .disabled(video.operation != nil || drawing.hasDrawing || video.playing)
        }
    }

    @ViewBuilder
    private func review(_ revision: TrackedMaskReviewRevision) -> some View {
        let sample = video.manualMaskFrame.flatMap { revision.sample(at: $0) }
        let playheadCovered = sample != nil
        let ready = video.readyForMaskDrawing && !drawing.hasDrawing && playheadCovered && editor.error == nil
        if let sample {
            let confidence = sample.frameConfidence.formatted(.percent.precision(.fractionLength(0)))
            Text("Frame \(sample.sampleIndex + 1) · \(sample.visibility.rawValue.capitalized) · Confidence \(confidence)")
                .font(.caption)
        } else {
            Text("The playhead is outside this tracked range").font(.caption).foregroundStyle(Desk.muted)
        }
        if revision.frameRange.count >= 2 {
            Button("Draw Correction Anchor") {
                if let frame = video.manualMaskFrame { drawing.beginCorrection(revision, at: frame) }
            }.disabled(!ready)
        }
        HStack {
            Button("First Frame") { video.seek(revision.frameRange.lowerBound) }
            Button("Last Frame") { video.seek(revision.frameRange.upperBound - 1) }
        }.disabled(video.operation != nil || drawing.hasDrawing)
        if revision.bundle.reviewState == .proposed || revision.bundle.reviewState == .needsReview,
           let selection = editor.selection {
            if !revision.reviewSpans.isEmpty { reviewMarkers(revision) }
            if let range = try? revision.sourceRange(for: selection) {
                Text("\(VideoTrackedMaskEditor.frameLabel(selection)) · \(VideoTrackedMaskEditor.timeLabel(range))")
                    .font(.caption).monospacedDigit()
                    .accessibilityLabel("Review selection, \(VideoTrackedMaskEditor.frameLabel(selection)), \(VideoTrackedMaskEditor.timeLabel(range)) source time")
            }
            HStack {
                Button("Set Review In") { editor.setIn(at: video.sample) }
                Button("Set Review Out") { editor.setOut(at: video.sample) }
            }.disabled(!ready)
            if !revision.canApprove(selection) {
                Text("This selection contains unknown visibility.").font(.caption).foregroundStyle(Desk.muted)
            }
            Button("Approve \(VideoTrackedMaskEditor.frameLabel(selection))") { editor.approve(in: video) }
                .disabled(!ready || !revision.canApprove(selection))
            Button("Mark \(VideoTrackedMaskEditor.frameLabel(selection)) Invisible") { editor.approve(in: video, markInvisible: true) }
                .disabled(!ready)
        }
    }

    @ViewBuilder
    private func reviewMarkers(_ revision: TrackedMaskReviewRevision) -> some View {
        let current = revision.reviewSpans.first { $0.frames.contains(video.sample) }
        let previous = revision.reviewSpans.last { $0.frames.upperBound <= video.sample }
        let next = revision.reviewSpans.first { video.sample < $0.frames.lowerBound }
        HStack {
            Button("Previous Marker") { if let previous { editor.selectSpan(previous, in: video) } }
                .disabled(previous == nil)
            Button("Next Marker") { if let next { editor.selectSpan(next, in: video) } }
                .disabled(next == nil)
        }.disabled(video.operation != nil || drawing.hasDrawing)
        if let current {
            Button("Select Marker \(VideoTrackedMaskEditor.frameLabel(current.frames))") { editor.selectSpan(current, in: video) }
                .disabled(video.operation != nil || drawing.hasDrawing)
            Text(current.reasons.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", "))
                .font(.caption).foregroundStyle(Desk.muted)
            if let reliable = current.lastReliableSampleIndices.first {
                Button("Last Reliable Frame \(reliable + 1)") { video.seek(reliable) }
                    .disabled(video.operation != nil || drawing.hasDrawing)
            }
        }
    }
}
