import SwiftUI
import ThemeGradePersistence

/// The saved styles on a video (N26): click one to preview it on the clip, then Keep Style or Discard.
struct VideoStyleSection: View {
    let video: VideoStudio

    var body: some View {
        let studio = video.studio, blocked = studio.videoStyleBlocker(video)
        if !studio.styles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    DeskHeader("Styles", "camera.filters")
                    Spacer()
                    HelpLink(.styles)
                }
                DeskHint("Click a style to preview it on the whole clip. On video it is used as it was learned.")
                ForEach(studio.styles) { style in
                    VideoStyleRow(video: video, style: style, blocked: blocked)
                }
                if let live = video.stylePreview {
                    let percent = live.strength.formatted(.percent.precision(.fractionLength(0)))
                    HStack(spacing: 10) {
                        Text("Strength").fontWeight(.medium)
                        Slider(value: Binding(get: { live.strength }, set: { studio.setVideoStyleStrength($0, video: video) }),
                               in: 0...1)
                            .accessibilityLabel("Style strength").accessibilityValue(percent)
                        Text(percent).font(Desk.mono).foregroundStyle(Desk.accent).frame(width: 44, alignment: .trailing)
                    }
                    HStack {
                        Button("Discard") { studio.discardVideoStyle(video) }
                            .buttonStyle(DeskButton()).help("Close the preview. Nothing is saved.")
                        Button("Keep Style") { studio.keepVideoStyle(video) }
                            .buttonStyle(DeskButton(primary: true))
                            .disabled(blocked != nil)
                            .help("Save this style on the clip as a new version")
                    }
                }
            }
        }
    }
}

private struct VideoStyleRow: View {
    let video: VideoStudio
    let style: StyleRecord
    let blocked: String?
    @State private var picture: NSImage?

    private var previewing: Bool { video.stylePreview?.style.id == style.id }
    private var used: Bool { !previewing && video.recipe?.globalLUT?.sha256 == style.lutSHA256 }

    var body: some View {
        Button { video.studio.previewVideoStyle(style, video: video) } label: {
            HStack(spacing: 10) {
                ZStack {
                    Desk.canvas
                    if let picture { Image(nsImage: picture).resizable().scaledToFill() }
                }.frame(width: 62, height: 40).clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        .foregroundStyle(previewing ? Desk.accent : .white)
                    if previewing || used {
                        Text(previewing ? "Previewing" : "On this clip").font(.caption).foregroundStyle(Desk.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(5).background(previewing ? Desk.accent.opacity(0.12) : Desk.raised, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(blocked != nil)
        .help(blocked ?? "Preview “\(style.name)” on this clip")
        .accessibilityLabel("Preview style \(style.name)")
        .accessibilityValue(previewing ? "Previewing" : used ? "On this clip" : "")
        .task(id: style.thumbnailSHA256) {
            picture = (try? video.studio.coordinator?.artifact(digest: style.thumbnailSHA256)).flatMap { $0 }.flatMap(NSImage.init(data:))
        }
    }
}
