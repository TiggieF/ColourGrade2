import AppKit
import Foundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

struct VideoReferenceControls: View {
    let video: VideoStudio
    @State private var showPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Choose Video Reference Frame…") { showPicker = true }
            if let index = video.studio.referenceSampleIndex {
                Text("Selected reference frame \(index + 1)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showPicker) {
            VideoReferencePicker(video: video, presented: $showPicker)
        }
    }
}

struct VideoReferencePicker: View {
    let video: VideoStudio
    @Binding var presented: Bool
    @State private var source: VideoSource?
    @State private var frame: StillImage?
    @State private var picture: CGImage?
    @State private var index = 0
    @State private var issue: String?
    @State private var decoding: Task<Void, Never>?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Open Reference Video…") { choose() }.disabled(loading)
            ZStack {
                Color.black
                if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFit() }
            }.frame(height: 300)
            if let source {
                let count = source.frameIndex.samples.count
                Slider(value: Binding(get: { Double(index) }, set: { index = Int($0); seek() }),
                       in: 0...Double(max(1, count - 1)), step: 1)
                    .accessibilityLabel("Reference presentation frame")
                Text("Frame \(index + 1) of \(count)").font(.caption)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { presented = false }
                Button("Use Frame") { use() }.buttonStyle(.borderedProminent).disabled(frame == nil || loading)
            }
        }.frame(width: 540).padding(16)
            .onDisappear { decoding?.cancel() }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.chooseWorkspaceURL { url in
            loading = true
            Task {
                do {
                    source = try await Task.detached { try await VideoMedia.inspect(url) }.value
                    index = 0
                    seek()
                } catch { issue = error.localizedDescription; loading = false }
            }
        }
    }

    private func seek() {
        guard let source, let renderer = video.studio.renderer, source.frameIndex.samples.indices.contains(index) else { return }
        decoding?.cancel()
        frame = nil
        loading = true
        let target = index
        let item = source.frameIndex.samples[target]
        let decode = Task.detached(priority: .userInitiated) {
            let decoder = try await VideoMedia.openFrameSource(source, startingAt: item.time)
            guard let decoded = try decoder.frame(), decoded.pts == item.time else {
                throw VideoMediaError.read("The selected reference presentation frame could not be decoded.")
            }
            let base = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
            return try VideoStudio.renderPreview(decoded.rgba, source: source, recipe: base, renderer: renderer, lut: nil)
        }
        decoding = Task {
            do {
                let result = try await withTaskCancellationHandler { try await decode.value } onCancel: { decode.cancel() }
                guard !Task.isCancelled, target == index else { return }
                picture = result.graded
                // Canonical reference derivatives are sRGB. Use the same explicit view transform.
                let base = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(),
                                    inputProfileID: .rec709, outputProfileID: .sRGB)
                let converted = try renderer.render(result.proxy.rgba, width: result.proxy.width,
                                                    height: result.proxy.height, recipe: base, viewProfile: .sRGB)
                frame = try StillMedia.open(StillMedia.encode(converted.rgba, width: result.proxy.width,
                                                            height: result.proxy.height, preset: .png))
                loading = false
            } catch {
                guard !Task.isCancelled else { return }
                self.issue = error.localizedDescription
                loading = false
            }
        }
    }

    private func use() {
        guard let source, let frame, let project = video.studio.project, let state = video.studio.coordinator else { return }
        do {
            let coverage = source.frameIndex.coverage
            let input = try VideoAssetInput(url: source.url, width: source.orientedWidth, height: source.orientedHeight,
                sourceStart: RationalTime(coverage.start), sourceEnd: RationalTime(coverage.end),
                frameIndex: CanonicalJSON.encode(source.frameIndex), codec: source.codec, bitDepth: source.bitDepth,
                orientation: source.orientation, expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
            _ = try state.importReferenceVideo(projectID: project.id, expectedRevision: project.revision, asset: input)
            video.studio.reference = frame
            video.studio.referenceID = UUIDv7.make()
            video.studio.referenceAssetID = input.id
            video.studio.referenceSampleIndex = index
            try video.studio.makeReferenceImage()
            try video.studio.saveReferenceOptions()
            video.status = "Selected exact video reference frame \(index + 1)"
            presented = false
        } catch { issue = error.localizedDescription }
    }
}
