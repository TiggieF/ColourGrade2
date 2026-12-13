import AVFoundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

struct VideoReferenceReview: Sendable {
    let matchID: UUID
    let before: CGImage
    let after: CGImage
    fileprivate let sourceVersion: VideoSourceVersion
}

struct VideoReferenceReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let video: VideoStudio
    let match: VideoReferenceMatch
    let apply: (VideoReferenceReview) throws -> Void
    @State private var review: VideoReferenceReview?
    @State private var error: String?

    private var activeReference: CGImage? {
        guard video.studio.primaryReference?.id == match.referenceID, video.referenceMatchIsCurrent(match) else { return nil }
        return video.studio.referenceImage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskHeader(match.label, "rectangle.split.2x1")
            Text("Frame \(match.reviewSample + 1)").font(.subheadline).foregroundStyle(.secondary)
            if let review {
                HStack(spacing: 12) {
                    if let activeReference { comparison(activeReference, title: "Reference", sourceFrame: false) }
                    comparison(review.before, title: "Saved grade")
                    comparison(review.after, title: "Proposed grade")
                }
                ScopeStrip(image: review.after, reference: activeReference, label: "Match")
            } else if error == nil {
                WorkspaceActivityIndicator("Preparing comparison…")
                    .frame(maxWidth: .infinity, minHeight: 300)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply Reference Match") {
                    guard let review else { return }
                    do { try apply(review) }
                    catch { self.error = error.localizedDescription }
                }
                .buttonStyle(DeskButton(primary: true))
                .disabled(review == nil || !video.referenceMatchIsCurrent(match))
            }
        }
        .padding(20)
        .frame(width: 760)
        .task {
            do {
                let preview = try await video.reviewOfflineReference(match)
                try Task.checkCancellation()
                review = preview
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private func comparison(_ image: CGImage, title: String, sourceFrame: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption)
            Image(decorative: image, scale: 1)
                .resizable().scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: 300)
                .background(.black)
                .accessibilityLabel(sourceFrame ? "\(title), frame \(match.reviewSample + 1)" : title)
        }
    }
}

extension VideoStudio {
    func referenceMatchIsCurrent(_ pending: VideoReferenceMatch) -> Bool {
        canUseSource && !hasDraftControls && operation == nil &&
            project?.id == pending.project.id && project?.revision == pending.project.revision &&
            clip?.id == pending.clip.id && clip?.workingGradeID == pending.clip.workingGradeID &&
            clip?.sourceAssetID == pending.clip.sourceAssetID && clip?.mappingID == pending.clip.mappingID &&
            source?.sha256 == pending.sourceDigest
    }

    private func referenceMatchState(_ pending: VideoReferenceMatch) throws -> ProjectCoordinator {
        guard referenceMatchIsCurrent(pending), let state = studio.coordinator,
              try state.project(id: pending.project.id).revision == pending.project.revision else {
            throw ContractError.invalid("This reference match belongs to an earlier edit. Fit the current reference again.")
        }
        return state
    }

    func reviewOfflineReference(_ pending: VideoReferenceMatch) async throws -> VideoReferenceReview {
        let state = try referenceMatchState(pending)
        guard let source, let sourceFrameIndexDigest, let renderer = studio.renderer,
              source.frameIndex.samples.indices.contains(pending.reviewSample) else {
            throw ContractError.invalid("The reference match frame is unavailable.")
        }
        func gradeInput(_ gradeID: UUID) throws -> (RecipeV1, CubeLUT?, FrozenLocalGrade?) {
            let recipe = try state.recipe(gradeID: gradeID)
            let plan = try recipe.hasSpatialEdits ? state.previewLocalGrade(gradeID: gradeID) : nil
            try plan?.validatePreview(recipe: recipe, sourceDigest: source.sha256, frameIndexDigest: sourceFrameIndexDigest)
            return (recipe, try studio.lut(for: recipe), plan)
        }
        let before = try gradeInput(pending.clip.workingGradeID)
        let after = try gradeInput(pending.gradeID)
        let frame = source.frameIndex.samples[pending.reviewSample]
        let maxEdge = previewMaxEdge
        let work = Task.detached(priority: .userInitiated) {
            var verifier = VideoPreviewSourceVerifier()
            let version = try verifier.verify(source)
            let decoder = try await VideoMedia.openFrameSource(source, startingAt: frame.time)
            while let decoded = try decoder.frame() {
                try Task.checkCancellation()
                if decoded.pts < frame.time { continue }
                guard decoded.pts == frame.time else { break }
                let saved = try Self.renderPreview(decoded.rgba, source: source, recipe: before.0.resolved(at: frame.pts),
                    renderer: renderer, lut: before.1, frame: frame, localGrade: before.2, maxEdge: maxEdge)
                let candidate = try Self.renderPreview(decoded.rgba, source: source, recipe: after.0.resolved(at: frame.pts),
                    renderer: renderer, lut: after.1, frame: frame, localGrade: after.2, maxEdge: maxEdge)
                try version.checkCurrent()
                return VideoReferenceReview(matchID: pending.id, before: saved.graded, after: candidate.graded,
                                            sourceVersion: version)
            }
            throw VideoMediaError.read("Could not decode the exact reference match frame.")
        }
        let review = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        _ = try referenceMatchState(pending)
        try review.sourceVersion.checkCurrent()
        return review
    }

    func applyOfflineReference(_ pending: VideoReferenceMatch, reviewed review: VideoReferenceReview) throws {
        let state = try referenceMatchState(pending)
        guard review.matchID == pending.id else {
            throw ContractError.invalid("Review this reference match before applying it.")
        }
        try review.sourceVersion.checkCurrent()
        _ = try state.applyCandidate(projectID: pending.project.id, expectedRevision: pending.project.revision,
                                     clipID: pending.clip.id, baseGradeID: pending.clip.workingGradeID, gradeID: pending.gradeID)
        try studio.refreshProject(choose: pending.clip.id)
        clip = studio.clip
        recipe = studio.recipe
        seek(sample)
        status = "Applied the scoped reference match"
    }
}
