import SwiftUI
import ThemeGradeMedia

struct SubjectDetectionButton: View {
    let editor: VideoMaskEditor
    let tracked: VideoTrackedMaskEditor
    let video: VideoStudio
    @State private var request: SubjectDetectionRequest?

    var body: some View {
        Button {
            request = SubjectDetectionRequest(editor: editor, tracked: tracked, video: video)
        } label: {
            Label("Find faces and people…", systemImage: "person.crop.rectangle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(DeskButton())
        .disabled(!video.readyForMaskDrawing || video.hasDraftControls || video.manualMaskFrame != editor.frame ||
                  editor.hasDrawing || editor.correction != nil || video.sourceFrameImage == nil)
        .help("Search the paused frame on this Mac. Choose a starting box or continue drawing manually.")
        .sheet(item: $request) { snapshot in
            SubjectDetectionSheet(request: snapshot, editor: editor, tracked: tracked, video: video)
        }
    }
}

struct SubjectDetectionSheet: View {
    let request: SubjectDetectionRequest
    let editor: VideoMaskEditor
    let tracked: VideoTrackedMaskEditor
    let video: VideoStudio
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [SubjectCandidate] = []
    @State private var version: VideoSourceVersion?
    @State private var selection = 0
    @State private var issue: String?

    private var choice: SubjectCandidate? {
        candidates.indices.contains(selection) ? candidates[selection] : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DeskHeader("Find faces and people", "person.crop.rectangle")
                Spacer()
                Text("Frame \(request.frame.sampleIndex + 1) · On this Mac").foregroundStyle(Desk.muted)
            }
            Image(decorative: request.image, scale: 1).resizable().scaledToFit()
                .overlay {
                    if let choice {
                        GeometryReader { geometry in
                            let rect = choice.bounds
                            let width = geometry.size.width / CGFloat(StillReferenceRectangle.maximum)
                            let height = geometry.size.height / CGFloat(StillReferenceRectangle.maximum)
                            Rectangle().strokeBorder(.black, lineWidth: 4)
                                .overlay(Rectangle().strokeBorder(Desk.accent, lineWidth: 2))
                                .frame(width: CGFloat(rect.maxX - rect.minX) * width,
                                       height: CGFloat(rect.maxY - rect.minY) * height)
                                .offset(x: CGFloat(rect.minX) * width, y: CGFloat(rect.minY) * height)
                        }
                    }
                }
                .frame(width: 610, height: 338).background(Desk.canvas)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Selected subject on frame \(request.frame.sampleIndex + 1)")
            if let issue {
                Text(issue).foregroundStyle(.orange)
            } else if version == nil {
                WorkspaceActivityIndicator("Checking the paused frame…")
            } else if candidates.isEmpty {
                Text("No clear face or person found. Draw a box manually or choose another frame.")
            } else {
                Picker("Starting box", selection: $selection) {
                    ForEach(candidates.indices, id: \.self) { i in
                        let item = candidates[i]
                        let percent = (item.bounds.minX + item.bounds.maxX) / 20_000
                        Text("\(i + 1) · \(item.kind.rawValue) · \(percent)% from left").tag(i)
                    }
                }
                Text("Check the edges before saving. Approve the mask and choose Track Frames to follow it through the shot.")
                    .foregroundStyle(Desk.muted).font(.caption)
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Use as Draft") {
                    guard let choice, let version else { return }
                    do {
                        try request.stage(choice, version: version, editor: editor, tracked: tracked, video: video)
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }
                .buttonStyle(DeskButton(primary: true))
                .disabled(choice == nil || version == nil || issue != nil)
            }
        }
        .padding(20).frame(width: 650).background(Desk.panel).preferredColorScheme(.dark)
        .task(id: request.id) {
            let work = Task.detached(priority: .userInitiated) { [image = request.image, source = request.source] in
                try Task.checkCancellation()
                var verifier = VideoPreviewSourceVerifier()
                let stamp = try verifier.verify(source)
                let boxes = try SubjectCandidate.find(in: image)
                try stamp.checkCurrent()
                return (boxes, stamp)
            }
            do {
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                guard editor.subjectRequestID == request.id else { return }
                candidates = result.0
                version = result.1
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { issue = "\(error.localizedDescription) You can still draw a box manually." }
            }
        }
        .onDisappear {
            if editor.subjectRequestID == request.id { editor.subjectRequestID = nil }
        }
    }
}
