import CoreGraphics
import Foundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

extension AssetRecord {
    /// The format this video's colours are restored from, as saved in the library.
    func savedColorFormat() throws -> VideoColorFormat {
        guard let format = VideoColorFormat(rawValue: colorFormat) else {
            throw ContractError.unsupported("This video’s colour format needs a newer version of ThemeGrade.")
        }
        return format
    }
}

extension VideoStudio {
    /// What to say about a clip's original colours when it needs the person's attention.
    enum FootageNotice: Equatable {
        /// The file names a format that this clip was not imported with.
        case named(VideoColorFormat)
        /// The picture looks like flat camera footage, but the file doesn't say which kind.
        case unknown
    }

    var footageNotice: FootageNotice? {
        guard canUseSource, let source, let asset = studio.asset, asset.mediaKind == .video, !asset.hasChosenColorFormat else { return nil }
        if source.recognition.evidence != .assumed, source.recognition.format != source.colorFormat {
            return .named(source.recognition.format)
        }
        return looksUngraded ? .unknown : nil
    }

    var canChangeColorFormat: Bool { canUseSource && operation == nil && !hasDraftControls && !drawingMask }

    /// Restores the clip's colours from another format. The grade stays as it is.
    func setColorFormat(_ format: VideoColorFormat) {
        guard canChangeColorFormat, let source, let clip, let project, let state = studio.coordinator else { return }
        stop()
        do {
            try state.setVideoColorFormat(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                          format: format.rawValue)
            try studio.refreshProject(choose: clip.id)
            footageCheck?.cancel()
            looksUngraded = false
            guard format != source.colorFormat else { return }
            invalidatePreview()
            image = nil
            sourceFrameImage = nil
            sourcePreview = nil
            let restored = source.reading(as: format)
            self.source = restored
            status = openedStatus(restored)
            seek(sample)
        } catch { issue = error.localizedDescription }
    }

    func openedStatus(_ source: VideoSource) -> String {
        let timing = source.frameIndex.isVariableFrameRate ? "variable frame rate" : "constant frame rate"
        let file = "\(source.codec.uppercased()) · \(source.bitDepth)-bit · \(timing)"
        guard source.colorFormat != .rec709 else { return file }
        let recognised = source.recognition.format == source.colorFormat && source.recognition.evidence != .assumed
        return "\(recognised ? "Recognised \(source.colorFormat.fullName)" : source.colorFormat.fullName) · original colours restored · \(file)"
    }

    /// Looks at three frames of a clip whose file says nothing special. It only ever leads to a suggestion.
    func checkForUngradedFootage() {
        footageCheck?.cancel()
        looksUngraded = false
        guard let source, let clip, let asset = studio.asset, !asset.hasChosenColorFormat, source.colorFormat == .rec709,
              source.recognition.evidence != .cameraNotes, recipe?.globalLUT == nil, !reducesPreviewForMemoryPressure else { return }
        let samples = source.frameIndex.samples
        let frames = Set([samples.count / 6, samples.count / 2, samples.count * 5 / 6]).sorted().map { samples[$0] }
        footageCheck = Task { [weak self] in
            let work = Task.detached(priority: .utility) { () -> Bool in
                var flat = 0
                for frame in frames {
                    let reader = try await VideoMedia.openFrameSource(source, startingAt: frame.time)
                    while let decoded = try reader.frame() {
                        try Task.checkCancellation()
                        guard decoded.pts >= frame.time else { continue }
                        if VideoMedia.looksFlat(decoded.rgba) { flat += 1 }
                        break
                    }
                }
                return flat * 2 > frames.count
            }
            let flat = try? await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, flat == true, let self, self.clip?.id == clip.id, self.source?.sha256 == source.sha256 else { return }
            self.looksUngraded = true
        }
    }
}

/// The colour format row in Adjust. It comes first because it is the first step of the grade.
struct OriginalColourControls: View {
    let video: VideoStudio
    @State private var comparing: FormatComparison?

    var body: some View {
        if let source = video.source {
            let asset = video.studio.asset
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Colour format")
                    Spacer()
                    Button("Compare…") { comparing = FormatComparison(video) }.accessibilityLabel("Compare colour formats")
                }
                Menu(source.colorFormat.fullName) {
                    Button("Automatic (\(source.recognition.format.fullName))") { video.setColorFormat(source.recognition.format) }
                    Divider()
                    ForEach(VideoColorFormat.Maker.allCases, id: \.self) { maker in
                        Menu(maker.rawValue) {
                            ForEach(VideoColorFormat.allCases.filter { $0.maker == maker }, id: \.self) { format in
                                Toggle(format.name, isOn: Binding(get: { format == source.colorFormat },
                                                                  set: { _ in video.setColorFormat(format) }))
                            }
                        }
                    }
                }.accessibilityLabel("Colour format").accessibilityValue(source.colorFormat.fullName)
                DeskHint(Self.explanation(source, chosen: asset?.hasChosenColorFormat == true))
            }
            .disabled(!video.canChangeColorFormat)
            .sheet(item: $comparing) { FormatComparisonSheet(comparison: $0, video: video) }
            Divider()
        }
    }

    static func explanation(_ source: VideoSource, chosen: Bool) -> String {
        let recognised = source.recognition.evidence != .assumed && source.recognition.format == source.colorFormat
        if source.colorFormat == .rec709 {
            return recognised || chosen ? "Ordinary video. Its colours are used as they are."
                : "The file doesn’t name its format, so it’s read as ordinary video."
        }
        return (recognised ? "Recognised from the file. " : "Chosen by you. ") + "The original colours are restored before your grade."
    }
}

/// One line above the tools when a clip probably needs its colours restored. Nothing changes until a button is clicked.
struct UngradedFootageNotice: View {
    let video: VideoStudio
    @State private var comparing: FormatComparison?

    var body: some View {
        Group {
            if let notice = video.footageNotice {
                VStack(alignment: .leading, spacing: 8) {
                    switch notice {
                    case .named(let format):
                        Label("This clip was filmed in \(format.fullName)", systemImage: "camera.aperture").font(.callout.weight(.semibold))
                        DeskHint("Restore its original colours first, then grade.")
                    case .unknown:
                        Label("This looks like ungraded camera footage", systemImage: "camera.aperture").font(.callout.weight(.semibold))
                        DeskHint("The file doesn’t say which camera format it is. Compare a few and pick the one that looks natural.")
                    }
                    HStack {
                        if case .named(let format) = notice {
                            Button("Restore Colours") { video.setColorFormat(format) }.buttonStyle(DeskButton(primary: true))
                        } else {
                            Button("Compare Formats…") { comparing = FormatComparison(video) }.buttonStyle(DeskButton(primary: true))
                        }
                        Button("Keep as It Is") { video.setColorFormat(video.source?.colorFormat ?? .rec709) }
                    }.disabled(!video.canChangeColorFormat)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Desk.raised)
                Divider()
            }
        }
        .sheet(item: $comparing) { FormatComparisonSheet(comparison: $0, video: video) }
    }
}

/// The frame on screen, ready to be shown as each format.
struct FormatComparison: Identifiable {
    let id = UUID()
    let source: VideoSource
    let frame: VideoFrameSample

    @MainActor init?(_ video: VideoStudio) {
        guard video.canChangeColorFormat, let source = video.source,
              source.frameIndex.samples.indices.contains(video.sample) else { return nil }
        video.stop()
        self.source = source
        frame = source.frameIndex.samples[video.sample]
    }

    /// Formats that are likely for this clip come first.
    var likely: [VideoColorFormat] {
        var list = [source.colorFormat, source.recognition.format, .rec709]
        for format in source.recognition.suggestions.prefix(8) { list.append(format) }
        return list.enumerated().filter { list.firstIndex(of: $1) == $0 }.map(\.element)
    }
    var others: [VideoColorFormat] { VideoColorFormat.allCases.filter { !likely.contains($0) } }

    /// A small copy of the frame with the colours as they are in the file.
    func readFrame() async throws -> StillImage {
        let filmed = source.reading(as: .rec709)
        let frame = frame
        return try await Task.detached(priority: .userInitiated) {
            let reader = try await VideoMedia.openFrameSource(filmed, startingAt: frame.time)
            while let decoded = try reader.frame() {
                guard decoded.pts >= frame.time else { continue }
                return VideoMedia.preview(decoded.rgba, source: filmed, maxEdge: 360)
            }
            throw VideoMediaError.read("The selected presentation sample is missing.")
        }.value
    }

    func picture(of image: StillImage, as format: VideoColorFormat) async -> CGImage? {
        let fullRange = source.fullRange
        return await Task.detached(priority: .userInitiated) {
            let pixels = format == .rec709 ? image.rgba : VideoColorConversion(format, fullRange: fullRange)(image.rgba)
            return try? VideoMedia.picture(pixels, width: image.width, height: image.height)
        }.value
    }
}

struct FormatComparisonSheet: View {
    let comparison: FormatComparison
    let video: VideoStudio
    @Environment(\.dismiss) private var dismiss
    @State private var frame: StillImage?
    @State private var pictures: [VideoColorFormat: CGImage] = [:]
    @State private var choice: VideoColorFormat?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compare Colour Formats").font(.headline)
            DeskHint("The same frame, with its colours restored from each format. Pick the one where skin, sky and greys look natural. Your grade is kept.")
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section("Most likely", comparison.likely)
                    section("All other formats", comparison.others)
                }.padding(.vertical, 2)
            }.frame(minHeight: 340, maxHeight: 520)
            HStack {
                if let choice { Text(choice.fullName).font(.callout).foregroundStyle(Desk.muted) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use This Format") {
                    let chosen = choice
                    dismiss()
                    if let chosen { video.setColorFormat(chosen) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(choice == nil)
            }
        }
        .padding(20).frame(width: 760)
        .background(Desk.panel).preferredColorScheme(.dark)
        .task {
            choice = comparison.source.colorFormat
            do {
                let read = try await comparison.readFrame()
                frame = read
                for format in comparison.likely + comparison.others {
                    try Task.checkCancellation()
                    pictures[format] = await comparison.picture(of: read, as: format)
                }
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    private func section(_ title: String, _ formats: [VideoColorFormat]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DeskCaption(title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(formats, id: \.self, content: card)
            }
        }
    }

    private func card(_ format: VideoColorFormat) -> some View {
        Button { choice = format } label: {
            VStack(alignment: .leading, spacing: 5) {
                ZStack {
                    Desk.canvas
                    if let picture = pictures[format] {
                        Image(decorative: picture, scale: 1).resizable().scaledToFit()
                    } else if problem == nil {
                        ProgressView().controlSize(.small)
                    }
                }.frame(height: 124).clipShape(RoundedRectangle(cornerRadius: 5))
                HStack {
                    Text(format.fullName).font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 4)
                    if format == comparison.source.colorFormat { Text("In use").font(.system(size: 11)).foregroundStyle(Desk.muted) }
                }
            }
            .padding(6)
            .background(choice == format ? Desk.accent.opacity(0.16) : Desk.raised, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(choice == format ? Desk.accent : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(format.fullName + (format == comparison.source.colorFormat ? ", in use" : "")).accessibilityAddTraits(choice == format ? .isSelected : [])
    }
}

extension VideoMedia {
    /// Turns Rec.709 video pixels into a picture for the screen, the way the viewer shows them.
    static func picture(_ rgba: [Float], width: Int, height: Int) throws -> CGImage {
        var shown = rgba
        for index in shown.indices where index % 4 != 3 {
            let light = pow(min(max(shown[index], 0), 1), 2.4)
            shown[index] = light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055
        }
        return try StillMedia.displayImage(shown, width: width, height: height)
    }
}
