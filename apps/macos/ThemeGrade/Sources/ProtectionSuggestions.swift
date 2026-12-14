import CoreGraphics
import Foundation
import SwiftUI
import Vision
import ThemeGradeContracts
import ThemeGradeMasks

/// The photo and saved grade a set of suggestions was made from.
struct ProtectionSuggestionBinding: Equatable, Sendable {
    let projectID: UUID
    let clipID: UUID
    let sourceDigest: String
    let workingGradeID: UUID

    func sameSource(as other: Self) -> Bool {
        projectID == other.projectID && clipID == other.clipID && sourceDigest == other.sourceDigest
    }
}

/// A draft box. It lives only in memory and is never saved, locked or approved by itself.
struct ProtectionSuggestion: Identifiable, Equatable, Sendable {
    let id = UUID()
    let candidate: SubjectCandidate

    init(_ candidate: SubjectCandidate) { self.candidate = candidate }

    var bounds: StillReferenceRectangle { candidate.bounds }
    var subject: ProtectionSubject { candidate.kind == .text ? .brand : .skin }
    var title: String { candidate.kind == .text ? "Text or logo" : "Face" }
    var symbol: String { candidate.kind == .text ? "textformat" : "person.crop.circle" }
}

struct ProtectionSuggestionSet: Equatable {
    let binding: ProtectionSuggestionBinding
    var items: [ProtectionSuggestion]
}

struct ProtectionSuggestionRun {
    let id: UUID
    let binding: ProtectionSuggestionBinding
    let task: Task<Void, Never>
}

/// Finds faces and text on this Mac with Vision. It makes no network requests.
enum ProtectionSuggestionFinder {
    /// Vision runs on a copy whose long edge is at most this size, so a 24-megapixel
    /// photo takes a fraction of a second. Normalised boxes cover the same picture,
    /// so they map straight back to the full-size source.
    static let detectionEdge = 1536
    static let faceLimit = 3
    static let textLimit = 3

    /// Face rectangles and text rectangles run on the device with fixed revisions.
    /// Neither request uses language models or downloads assets.
    static func requests() -> (faces: VNDetectFaceRectanglesRequest, text: VNDetectTextRectanglesRequest) {
        let faces = VNDetectFaceRectanglesRequest()
        faces.revision = VNDetectFaceRectanglesRequestRevision3
        let text = VNDetectTextRectanglesRequest()
        text.revision = VNDetectTextRectanglesRequestRevision1
        text.reportCharacterBoxes = false
        return (faces, text)
    }

    @Sendable static func find(in image: CGImage) throws -> [SubjectCandidate] {
        try Task.checkCancellation()
        let small = try detectionImage(image)
        try Task.checkCancellation()
        let (faces, text) = requests()
        try VNImageRequestHandler(cgImage: small, orientation: .up, options: [:]).perform([faces, text])
        try Task.checkCancellation()
        let people = (faces.results ?? []).sorted { $0.confidence > $1.confidence }
            .compactMap { SubjectCandidate(kind: .face, visionBox: $0.boundingBox, confidence: $0.confidence) }
            .prefix(faceLimit).sorted { $0.bounds.minX < $1.bounds.minX }
        let words = (text.results ?? []).filter { $0.confidence >= 0.5 }.map(\.boundingBox)
        let blocks = textBlocks(words, width: small.width, height: small.height)
            .compactMap { SubjectCandidate(kind: .text, visionBox: $0, confidence: 1) }
            .prefix(textLimit)
        return Array(people) + Array(blocks)
    }

    static func detectionImage(_ image: CGImage, maximumEdge: Int = detectionEdge) throws -> CGImage {
        let edge = max(image.width, image.height)
        guard edge > maximumEdge else { return image }
        let scale = Double(maximumEdge) / Double(edge)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ContractError.invalid("The photo could not be prepared for suggestions.")
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let copy = context.makeImage() else {
            throw ContractError.invalid("The photo could not be prepared for suggestions.")
        }
        return copy
    }

    /// Joins the words of a line and the lines of a block, so a caption or logo is one area.
    /// Boxes stay in Vision's normalised bottom-left space; padding is measured in pixels
    /// of the detection image so it is even on both axes. Largest blocks come first.
    static func textBlocks(_ boxes: [CGRect], width: Int, height: Int) -> [CGRect] {
        let w = CGFloat(width), h = CGFloat(height)
        guard w > 0, h > 0 else { return [] }
        var blocks: [CGRect] = []
        for box in boxes where [box.minX, box.minY, box.width, box.height].allSatisfy(\.isFinite)
            && box.width > 0 && box.height > 0 {
            let pixels = CGRect(x: box.minX * w, y: box.minY * h, width: box.width * w, height: box.height * h)
            var merged = pixels.insetBy(dx: -pixels.height * 0.25, dy: -pixels.height * 0.25)
            var joined = true
            while joined {
                joined = false
                for index in blocks.indices.reversed() where blocks[index].intersects(merged) {
                    merged = merged.union(blocks.remove(at: index))
                    joined = true
                }
            }
            blocks.append(merged)
        }
        // A box over most of the frame would protect everything, so leave those to the person.
        return blocks.filter { $0.width * $0.height <= w * h * 0.5 }
            .sorted { $0.width * $0.height > $1.width * $1.height }
            .map { CGRect(x: $0.minX / w, y: $0.minY / h, width: $0.width / w, height: $0.height / h) }
    }
}

extension Studio {
    static let staleSuggestionNotice = "The photo or its grade changed, so the suggestions were cleared. Choose Suggest areas again."

    var protectionSuggestionBinding: ProtectionSuggestionBinding? {
        guard let project, let clip, let asset, asset.mediaKind == .still, clip.sourceAssetID == asset.id else { return nil }
        return ProtectionSuggestionBinding(projectID: project.id, clipID: clip.id, sourceDigest: asset.sha256,
                                           workingGradeID: clip.workingGradeID)
    }

    /// Suggestions for the photo and grade on screen. Anything else is hidden.
    var currentProtectionSuggestions: [ProtectionSuggestion] {
        guard let set = protectionSuggestions, set.binding == protectionSuggestionBinding else { return [] }
        return set.items
    }

    var canSuggestProtection: Bool {
        canProtectStill && originalImage != nil && protectionSuggestionRun == nil && protectionSuggestionBinding != nil
    }

    /// Looks for faces and text in the original photo. Results are drafts for the
    /// person to check; this never writes to the project.
    @discardableResult
    func suggestProtectionAreas(
        finder: @escaping @Sendable (CGImage) throws -> [SubjectCandidate] = ProtectionSuggestionFinder.find
    ) -> Task<Void, Never>? {
        guard canSuggestProtection, let binding = protectionSuggestionBinding, let image = originalImage else { return nil }
        protectionSuggestions = nil
        protectionSuggestionNotice = nil
        let id = UUID()
        let work = Task.detached(priority: .userInitiated) { try finder(image) }
        let task = Task { [weak self] in
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, self.protectionSuggestionRun?.id == id else { return }
            self.protectionSuggestionRun = nil
            guard self.protectionSuggestionBinding == binding else {
                self.protectionSuggestionNotice = Self.staleSuggestionNotice
                return
            }
            switch result {
            case .success(let found):
                self.protectionSuggestions = ProtectionSuggestionSet(binding: binding, items: found.map(ProtectionSuggestion.init))
            case .failure(let error):
                self.protectionSuggestionNotice = "Suggestions are unavailable. \(error.localizedDescription) Draw a box instead."
            }
        }
        protectionSuggestionRun = ProtectionSuggestionRun(id: id, binding: binding, task: task)
        return task
    }

    /// Returns the suggestion only while its photo, clip and grade are still on screen.
    /// Otherwise the whole set is discarded and a short message explains why.
    func checkedProtectionSuggestion(_ id: UUID) -> ProtectionSuggestion? {
        guard let set = protectionSuggestions, let item = set.items.first(where: { $0.id == id }) else { return nil }
        guard set.binding == protectionSuggestionBinding else {
            protectionSuggestions = nil
            protectionSuggestionNotice = Self.staleSuggestionNotice
            return nil
        }
        return item
    }

    func dismissProtectionSuggestion(_ id: UUID) {
        guard var set = protectionSuggestions else { return }
        set.items.removeAll { $0.id == id }
        protectionSuggestions = set.items.isEmpty ? nil : set
    }

    /// Saves the box the person checked as an ordinary appearance lock.
    func protectSuggestedArea(_ rect: StillReferenceRectangle, suggestion: ProtectionSuggestion) throws {
        guard let set = protectionSuggestions, set.items.contains(where: { $0.id == suggestion.id }),
              set.binding == protectionSuggestionBinding else {
            protectionSuggestions = nil
            protectionSuggestionNotice = Self.staleSuggestionNotice
            throw ContractError.invalid(Self.staleSuggestionNotice)
        }
        try protectStillRegion(rect, subject: suggestion.subject)
        // The new lock made a new working grade. The other boxes describe the same
        // source pixels, so they stay available for the grade that holds this lock.
        guard let now = protectionSuggestionBinding, now.sameSource(as: set.binding) else { return }
        let rest = set.items.filter { $0.id != suggestion.id }
        protectionSuggestions = rest.isEmpty ? nil : ProtectionSuggestionSet(binding: now, items: rest)
        protectionSuggestionNotice = nil
    }

    /// Called whenever the clip, source or working grade is reloaded.
    func retireStaleProtectionSuggestions() {
        let current = protectionSuggestionBinding
        var retired = false
        if let set = protectionSuggestions, set.binding != current {
            protectionSuggestions = nil
            retired = !set.items.isEmpty
        }
        if let run = protectionSuggestionRun, run.binding != current {
            run.task.cancel()
            protectionSuggestionRun = nil
            retired = true
        }
        if retired { protectionSuggestionNotice = Self.staleSuggestionNotice }
    }
}

struct ProtectionSuggestionList: View {
    let studio: Studio
    let use: (ProtectionSuggestion) -> Void

    var body: some View {
        let items = studio.currentProtectionSuggestions
        VStack(alignment: .leading, spacing: 8) {
            Button {
                studio.suggestProtectionAreas()
            } label: {
                Label("Suggest areas", systemImage: "sparkle.magnifyingglass").frame(maxWidth: .infinity)
            }
            .buttonStyle(DeskButton())
            .disabled(!studio.canSuggestProtection)
            .help("Look for faces and text in this photo on this Mac. Nothing is protected until you check a box and save it.")
            if studio.protectionSuggestionRun != nil {
                WorkspaceActivityIndicator("Looking for faces and text…")
            } else if let notice = studio.protectionSuggestionNotice {
                Label(notice, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let set = studio.protectionSuggestions, set.binding == studio.protectionSuggestionBinding,
                      set.items.isEmpty {
                DeskHint("No faces or text found. Draw a box instead.")
            }
            if !items.isEmpty {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack {
                        Image(systemName: item.symbol).foregroundStyle(Desk.accent)
                        Text("\(index + 1) · \(item.title)")
                        Spacer()
                        Button("Use") { use(item) }
                            .disabled(!studio.canProtectStill)
                            .accessibilityLabel("Use suggestion \(index + 1), \(item.title)")
                        Button("Dismiss") { studio.dismissProtectionSuggestion(item.id) }
                            .accessibilityLabel("Dismiss suggestion \(index + 1), \(item.title)")
                    }
                }
                DeskHint("Suggestions are drafts. Use opens the box so you can adjust it before you protect it.")
            }
        }
        .onAppear { studio.retireStaleProtectionSuggestions() }
    }
}

/// Numbered dashed outlines over the fitted photo. The list in Protect is the accessible version.
struct ProtectionSuggestionOutlines: View {
    let suggestions: [ProtectionSuggestion]
    let imageWidth: Int
    let imageHeight: Int

    var body: some View {
        GeometryReader { layout in
            let viewport = MaskViewRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
            if let mapping = try? MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: imageWidth,
                                                     orientedSourceHeight: imageHeight) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, item in
                    let box = item.bounds.displayBounds(in: mapping.displayBounds)
                    Rectangle().strokeBorder(.black.opacity(0.75), lineWidth: 3)
                        .overlay(Rectangle().strokeBorder(Desk.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                        .overlay(alignment: .topLeading) {
                            Text("\(index + 1)").font(Desk.micro).foregroundStyle(Desk.canvas)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Desk.accent, in: RoundedRectangle(cornerRadius: 3))
                                .offset(x: 3, y: 3)
                        }
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
