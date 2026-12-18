import CoreGraphics
import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import Vision

/// A measurement in progress.
struct ClarityRun {
    let id: UUID
    let task: Task<Void, Never>
}

/// Make Clearer (N21): measures the open photo's blur and grain, then sets Sharpness and Texture for it.
extension Studio {
    nonisolated static let texture = 0.5
    /// Raised texture makes skin look rough, so a photo with a face starts lower.
    nonisolated static let textureWithFaces = 0.2

    var visibleDetail: DetailV1? { (draft ?? recipe)?.detail }

    /// Why a photo can't be made clearer now, or nil.
    var clarityUnavailableReason: String? {
        if clarityRun != nil { return "Measuring the photo…" }
        return areaUnavailableReason
    }

    @discardableResult
    func makeClearer(hasFace: @escaping @Sendable (CGImage) throws -> Bool = Studio.showsFace) -> Task<Void, Never>? {
        if let reason = clarityUnavailableReason { error = reason; return nil }
        guard let preview, let asset, let coordinator, let clip, recipe?.detail == nil else { return nil }
        let library = SourceLibrary(coordinator), held = fullPixels
        commitDraft()
        clarityNotice = nil
        let id = UUID()
        let work = Task.detached(priority: .userInitiated) { () throws -> (detail: DetailV1, face: Bool) in
            let photo = try held ?? library.readStill(asset)
            try Task.checkCancellation()
            let reading = try PhotoDetail.measure(photo.rgba, width: photo.width, height: photo.height)
            try Task.checkCancellation()
            // Without an answer about faces, the gentler setting is the safe one.
            let picture = try StillMedia.displayImage(preview.rgba, width: preview.width, height: preview.height)
            let face = (try? hasFace(picture)) ?? true
            return (DetailV1(sharpness: 1, texture: face ? Self.textureWithFaces : Self.texture, blur: reading.blur,
                             edge: max(photo.width, photo.height), grain: reading.grain, noise: reading.noise), face)
        }
        let task = Task { [weak self] in
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, self.clarityRun?.id == id else { return }
            self.clarityRun = nil
            // A slider may have moved meanwhile. The measurement is of the photo, so it still fits.
            guard self.clip?.id == clip.id, self.preview?.sourceDigest == preview.sourceDigest else { return }
            switch result {
            case .success(let found):
                if let reason = self.areaUnavailableReason { self.clarityNotice = reason; return }
                self.commitDraft()
                guard var next = self.recipe, next.detail == nil else { return }
                next.detail = found.detail
                self.commit(next, label: "Make Clearer")
                if found.face { self.clarityNotice = "Texture starts lower because the photo may show a face." }
            case .failure(let error):
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
        clarityRun = ClarityRun(id: id, task: task)
        return task
    }

    func setDetail(_ key: WritableKeyPath<DetailV1, Double>, _ value: Double) {
        change { $0.detail?[keyPath: key] = value }
    }

    func removeClarity() {
        guard var next = recipe, next.detail != nil else { return }
        draft = nil
        clarityNotice = nil
        next.detail = nil
        commit(next, label: "Remove Clarity")
    }

    /// Called whenever another photo is opened.
    func retireClarity() {
        clarityNotice = nil
        showsRemovedNoise = false
        clarityRun?.task.cancel()
        clarityRun = nil
        ClearerPhotos.shared.forget()
    }

    /// Looks for faces on this Mac. Only the answer is used; where and who is never kept.
    @Sendable nonisolated static func showsFace(_ image: CGImage) throws -> Bool {
        let faces = ProtectionSuggestionFinder.requests().faces
        try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([faces])
        return faces.results?.isEmpty == false
    }
}

extension DetailV1 {
    /// What was measured, in plain words.
    var summary: String {
        if blur == 0 { return "This photo is already sharp. Texture still brings out fine detail." }
        let size = blur.formatted(.number.precision(.fractionLength(1)))
        return blur < 2 ? "This photo is slightly soft, by about \(size) pixels."
            : "This photo is quite soft, by about \(size) pixels. It will look clearer, but detail the camera missed can’t come back."
    }
}

struct ClaritySection: View {
    let studio: Studio

    var body: some View {
        Group {
            HStack {
                DeskHeader("Clarity", "sparkles")
                Spacer()
                if studio.visibleDetail != nil {
                    Button("Remove") { studio.removeClarity() }.help("Take the sharpening and texture off this photo")
                }
            }
            if let detail = studio.visibleDetail {
                AdjustmentSlider(label: "Sharpness", value: detail.sharpness, scale: .amount,
                                 set: { studio.setDetail(\.sharpness, $0) }, commit: { studio.commitDraft(label: "Sharpness") })
                    .disabled(detail.blur == 0)
                AdjustmentSlider(label: "Texture", value: detail.texture, scale: .amount,
                                 set: { studio.setDetail(\.texture, $0) }, commit: { studio.commitDraft(label: "Texture") })
                DeskHint(detail.summary)
                if let notice = studio.clarityNotice { DeskHint(notice) }
                if !studio.fullResolution { DeskHint("Zoom to 100% (⌥⌘0) to judge it.") }
            } else {
                Button { studio.makeClearer() } label: {
                    Label("Make Clearer", systemImage: "sparkles").frame(maxWidth: .infinity)
                }
                .buttonStyle(DeskButton())
                .disabled(studio.clarityUnavailableReason != nil)
                .help(studio.clarityUnavailableReason ?? "Remove the photo’s own blur and bring out fine texture")
                if studio.clarityRun != nil {
                    WorkspaceActivityIndicator("Measuring the photo…")
                } else if let notice = studio.clarityNotice {
                    DeskHint(notice)
                } else {
                    DeskHint("Measures how soft and grainy this photo is, then sharpens by that much. It uses no generative AI.")
                }
            }
        }
    }
}
