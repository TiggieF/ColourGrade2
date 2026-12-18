import SwiftUI

enum Desk {
    static let canvas = Color(white: 0.052)
    static let base = Color(red: 0.091, green: 0.095, blue: 0.105)
    static let panel = Color(red: 0.122, green: 0.126, blue: 0.14)
    static let raised = Color.white.opacity(0.065)
    static let rule = Color.white.opacity(0.1)
    static let muted = Color(white: 0.7)
    static let accent = Color(red: 0.75, green: 0.93, blue: 0.49)
    static let spectrum: [Color] = [
        Color(red: 0.40, green: 0.69, blue: 1),
        Color(red: 0.37, green: 0.86, blue: 0.84),
        accent, Color(red: 1, green: 0.74, blue: 0.38),
        Color(red: 1, green: 0.47, blue: 0.44),
        Color(red: 0.88, green: 0.48, blue: 0.88)
    ]
    static let micro = Font.system(size: 10, weight: .semibold)
    static let mono = Font.system(size: 11, weight: .medium, design: .monospaced)
}

struct DeskHeader: View {
    let title: String
    let icon: String
    init(_ title: String, _ icon: String) { self.title = title; self.icon = icon }
    var body: some View {
        Label(title, systemImage: icon)
            .font(.system(size: 14, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

struct DeskCaption: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(Desk.micro).tracking(1.1).foregroundStyle(Desk.muted)
    }
}

/// One short line of guidance under a control, larger than a caption so it stays readable.
struct DeskHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Desk.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct DeskButton: ButtonStyle {
    var selected = false
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(primary ? Desk.canvas : selected ? Desk.accent : Color.white)
            .padding(.horizontal, 10).frame(minHeight: 29)
            .background(primary ? Desk.accent : selected ? Desk.accent.opacity(0.12) : Desk.raised,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.65 : 1)
    }
}

struct DeskToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? Desk.accent : Desk.muted)
                configuration.label.font(.system(size: 12))
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

enum ToolPage: String, CaseIterable {
    case match = "Match", adjust = "Adjust", protect = "Protect", history = "History", shots = "Shots"

    var symbol: String {
        switch self {
        case .match: "rectangle.on.rectangle"
        case .adjust: "slider.horizontal.3"
        case .protect: "shield.lefthalf.filled"
        case .history: "clock.arrow.circlepath"
        case .shots: "film"
        }
    }
}

struct ToolTabs: View {
    @Binding var selection: ToolPage
    var video = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach([ToolPage.match, .adjust, .protect, video ? .shots : .history], id: \.self) { page in
                let selected = page == selection
                Button { selection = page } label: {
                    VStack(spacing: 5) {
                        Image(systemName: page.symbol).font(.system(size: 15, weight: .medium))
                        Text(page.rawValue).font(.system(size: 11, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity).frame(height: 55)
                    .foregroundStyle(selected ? Desk.accent : Desk.muted)
                    .contentShape(Rectangle())
                    .overlay(alignment: .bottom) {
                        if selected { Rectangle().fill(Desk.accent).frame(height: 2) }
                    }
                }.buttonStyle(.plain)
                    .accessibilityLabel(page.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.background(Desk.base)
    }
}

struct DeskGroup: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            configuration.label.font(.headline)
            configuration.content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Desk.raised, in: RoundedRectangle(cornerRadius: 9))
    }
}

struct StudioMark: View {
    var body: some View {
        ZStack {
            ForEach(0..<6) { i in
                Capsule()
                    .fill(Desk.spectrum[i])
                    .frame(width: 6, height: 14)
                    .rotationEffect(.degrees(36))
                    .offset(y: -10).rotationEffect(.degrees(Double(i) * 60))
            }
        }.frame(width: 32, height: 32).accessibilityHidden(true)
    }
}

/// Decorative spectrum on the import screen. Measurement views draw only from media.
private struct SpectrumLines: View {
    var body: some View {
        Canvas { context, size in
            context.translateBy(x: 0, y: size.height * 0.04)
            for i in 0..<42 {
                let t = Double(i) / 41
                let w = size.width
                let h = size.height * 0.92
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h * (0.6 - 0.24 * t)))
                path.addCurve(to: CGPoint(x: w * 0.52, y: h * (0.15 + 0.66 * t)),
                              control1: CGPoint(x: w * 0.18, y: h * (0.53 + t * 0.15)),
                              control2: CGPoint(x: w * 0.22, y: h * (1.4 - 1.65 * t)))
                path.addCurve(to: CGPoint(x: w, y: h * (0.45 + 0.1 * t)),
                              control1: CGPoint(x: w * 0.76, y: h * (-0.5 + 1.85 * t)),
                              control2: CGPoint(x: w * 0.81, y: h * (1.12 - 1.05 * t)))
                context.stroke(path, with: .linearGradient(Gradient(colors: Desk.spectrum),
                    startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 0.85)
            }
        }
        .mask(LinearGradient(colors: [.clear, .white, .white, .white, .clear], startPoint: .leading, endPoint: .trailing))
        .accessibilityHidden(true)
    }
}

struct StartGrading: View {
    let studio: Studio
    let video: VideoStudio

    var body: some View {
        VStack(spacing: 0) {
            SpectrumLines().frame(maxWidth: 620).frame(height: 154).padding(.bottom, 18)
            Text("Start a grade").font(.system(size: 29, weight: .semibold))
            Text("Import a photo or video, choose a reference with the look you want, and match it.")
                .font(.system(size: 14)).foregroundStyle(Desk.muted).padding(.top, 9)
            HStack(spacing: 10) {
                Button { studio.pickStill() } label: { Label("Import Photo", systemImage: "photo") }
                    .buttonStyle(DeskButton(primary: true))
                Button { video.pick() } label: { Label("Import Videos", systemImage: "film") }
                    .buttonStyle(DeskButton()).disabled(video.operation != nil)
                Button { video.pickFinalCutTimeline() } label: { Label("Final Cut Timeline", systemImage: "timeline.selection") }
                    .buttonStyle(DeskButton()).disabled(video.operation != nil)
            }.fixedSize().padding(.top, 25)
            Label("or drop photos or a video here", systemImage: "arrow.down.doc")
                .font(.callout).foregroundStyle(Desk.muted).padding(.top, 12)
            HStack(spacing: 16) {
                // The sample is the quickest way to see a match, so it is a real button (N10).
                Button { studio.openSample() } label: { Label("Try the sample", systemImage: "sparkles") }
                    .buttonStyle(DeskButton())
                    .help("Open a sample photo and reference to see how matching works")
                Button("Open project…") { studio.importProjectBundle() }
                    .buttonStyle(.plain).foregroundStyle(Desk.muted)
            }.fixedSize().padding(.top, 18)
            HStack(alignment: .top, spacing: 22) {
                startStep("1", "Import", "Add the photo or video you want to grade.")
                startStep("2", "Reference", "Pick a photo or frame whose colours you like.")
                startStep("3", "Match", "Match to the reference, then fine-tune.")
                startStep("4", "Export", "Save a finished photo, video or LUT.")
            }.frame(maxWidth: 640).padding(.top, 34)
        }.padding(.bottom, 50).multilineTextAlignment(.center)
    }

    private func startStep(_ number: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(number).font(.system(size: 11, weight: .bold)).foregroundStyle(Desk.canvas)
                .frame(width: 20, height: 20).background(Desk.accent, in: Circle())
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(Desk.muted)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

struct ReferenceComparison: View {
    let reference: CGImage
    let result: CGImage
    var resultLabel = "Result"

    var body: some View {
        GeometryReader { geometry in
            let aspect = Double(result.width) / Double(result.height)
            let wide = geometry.size.width > geometry.size.height * aspect
            let layout = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
            layout {
                pane(reference, "Reference")
                pane(result, resultLabel)
            }
        }.padding(9)
    }

    private func pane(_ image: CGImage, _ label: String) -> some View {
        VStack(spacing: 5) {
            DeskCaption(label)
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
}

/// The toolbar Export button. It takes the accent only once there is a saved grade to export (N10),
/// so the step bar's next action stays the most visible thing until then.
struct ExportMenuStyle: ViewModifier {
    var prominent = true
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        let accent = prominent && enabled
        content.menuStyle(.borderlessButton).fixedSize().fontWeight(accent ? .semibold : .regular)
            .tint(accent ? Desk.canvas : .primary)
            .foregroundStyle(accent ? Desk.canvas : Color.primary.opacity(enabled ? 1 : 0.4))
            .padding(.horizontal, 11).frame(height: 29)
            .background(accent ? Desk.accent : Desk.raised, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The standard disclosure arrow, with the label text opening and closing the section too.
struct DeskDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        DisclosureGroup(isExpanded: configuration.$isExpanded) {
            configuration.content
        } label: {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { configuration.isExpanded.toggle() } }
        }
        .disclosureGroupStyle(.automatic)
    }
}

struct BrowserRow: View {
    let title: String
    let symbol: String
    let selected: Bool
    var detail: String?
    var thumbnail: CGImage?
    /// File names keep their extension; project and theme names read from the start.
    var truncation: Text.TruncationMode = .middle
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                        .frame(width: 38, height: 31).clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: symbol)
                        .foregroundStyle(selected ? Desk.accent : Desk.muted)
                        .frame(width: detail == nil ? 17 : 38, height: detail == nil ? 20 : 31)
                        .background(detail == nil ? Color.clear : Desk.raised, in: RoundedRectangle(cornerRadius: 4))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(truncation)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Desk.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(selected ? Desk.accent.opacity(0.095) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(Desk.accent).frame(width: 2, height: 19) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
