import AVFoundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

struct ApprovedVideoFrame: Sendable {
    let assetName: String
    let gradeLabel: String
    let sample: VideoFrameSample
    let timecode: String
    let original: CGImage
    let approved: CGImage
}

extension Studio {
    func replayApprovedVideoFrame(_ example: ApprovedExampleRecord) async throws -> ApprovedVideoFrame {
        guard let state = coordinator, let renderer, let project,
              try state.approvedExamples(projectID: project.id).contains(example) else {
            throw ContractError.invalid("Choose an approved video from the current theme.")
        }
        let grade = try state.grade(id: example.gradeID)
        let asset = try state.asset(id: example.sourceAssetID)
        guard asset.mediaKind == .video, grade.sourceAssetID == asset.id,
              let indexDigest = asset.frameIndexDigest else {
            throw ContractError.invalid("The approved example has no saved video frame index.")
        }
        let descriptor = try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: example.descriptorDigest))
        guard descriptor["source_asset_id"] == .uuid(asset.id),
              let times = descriptor["representative_sample_times"]?.arrayValue, times.count == 1 else {
            throw ContractError.invalid("The approved video has no single recorded presentation time.")
        }
        let time = try CanonicalJSON.decode(RationalTime.self, from: CanonicalJSON.encode(times[0]))
        let recipe = try state.recipe(gradeID: grade.id)
        let lut = try lut(for: recipe)

        let library = SourceLibrary(state)
        let work = Task.detached(priority: .userInitiated) {
            let source = try await library.inspectVideo(assetID: asset.id, expectedDigest: asset.sha256)
            guard source.sha256 == asset.sha256, source.byteLength == asset.byteLength else {
                throw VideoMediaError.sourceChanged
            }
            let index = try CanonicalJSON.encode(source.frameIndex)
            guard ContentDigest.sha256(index) == indexDigest,
                  let frame = source.frameIndex.samples.first(where: { $0.pts == time }) else {
                throw ContractError.invalid("The recorded frame no longer matches the saved video index.")
            }
            let range = try RationalRange(start: frame.pts, end: RationalTime(frame.time + frame.length))
            let plan = try recipe.hasSpatialEdits ? library.freezeLocalGrade(gradeID: grade.id, sourceRange: range) : nil
            try plan?.validateExport(recipe: recipe, sourceDigest: asset.sha256, frameIndexDigest: indexDigest,
                                     sourceRange: range)
            let maxEdge = try library.savedPreviewMaxEdge(digest: example.sourcePreviewDigest)
            var verifier = VideoPreviewSourceVerifier()
            let sourceVersion = try verifier.verify(source)
            let decoder = try await VideoMedia.openFrameSource(source, startingAt: frame.time)
            while let decoded = try decoder.frame() {
                try Task.checkCancellation()
                if decoded.pts < frame.time { continue }
                guard decoded.pts == frame.time else { break }
                let replay = try VideoStudio.renderPreview(decoded.rgba, source: source,
                    recipe: recipe.resolved(at: frame.pts), renderer: renderer, lut: lut, frame: frame, localGrade: plan,
                    maxEdge: maxEdge)
                try sourceVersion.checkCurrent()
                return (ApprovedVideoFrame(assetName: asset.name, gradeLabel: grade.label, sample: frame,
                                           timecode: VideoTimecode.label(at: frame.sampleIndex, in: source.frameIndex) ?? "—",
                                           original: replay.original, approved: replay.graded), sourceVersion)
            }
            throw VideoMediaError.read("The recorded presentation frame could not be decoded.")
        }
        let (frame, sourceVersion) = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        guard self.project?.id == project.id, self.project?.themeVersionID == project.themeVersionID,
              try state.approvedExamples(projectID: project.id).contains(example) else {
            throw ContractError.invalid("The current theme changed while replaying this video.")
        }
        try sourceVersion.checkCurrent()
        return frame
    }
}

struct ApprovedVideoReplaySheet: View {
    @Environment(\.dismiss) private var dismiss
    let studio: Studio
    let example: ApprovedExampleRecord
    @State private var frame: ApprovedVideoFrame?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let frame {
                Text(frame.assetName).font(.headline)
                Text("Frame \(frame.sample.sampleIndex + 1) · \(frame.timecode)")
                    .foregroundStyle(Desk.muted)
                HStack(alignment: .top, spacing: 12) {
                    comparison(frame.original, title: "Original")
                    comparison(frame.approved, title: frame.gradeLabel)
                }
            } else if let error {
                Text("Approved Frame Unavailable").font(.headline)
                Text(error)
            } else {
                WorkspaceActivityIndicator("Replaying approved frame…")
                    .frame(maxWidth: .infinity, minHeight: 300)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760)
        .task {
            do { frame = try await studio.replayApprovedVideoFrame(example) }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
        }
    }

    private func comparison(_ image: CGImage, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption)
            Image(decorative: image, scale: 1)
                .resizable().scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: 300)
                .background(.black)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
