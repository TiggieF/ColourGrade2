import SwiftUI
import ThemeGradeCore
import ThemeGradeMedia

/// Learn a named style from a before-and-after picture (N17).
struct LearnStyleSheet: View {
    @Bindable var lesson: StyleLesson
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var dropping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DeskHeader("Learn a Style", "camera.filters")
                Spacer()
                if lesson.source != nil {
                    Button("Choose Another Picture…") { choose() }.buttonStyle(DeskButton())
                }
            }
            if let picture = lesson.picture {
                pictures(picture)
                controls
                result
            } else {
                opening
            }
            if let message = failure ?? lesson.problem {
                note(message, "exclamationmark.triangle", .orange)
            }
            Divider()
            buttons
        }
        .padding(20).frame(width: 884).background(Desk.panel).preferredColorScheme(.dark).tint(Desk.accent)
        .dropDestination(for: URL.self) { urls, _ in
            open(urls)
            return true
        } isTargeted: { dropping = $0 }
        .modifier(DropHighlight(active: dropping, label: "Drop to learn from this picture"))
        .onDisappear { lesson.close() }
    }

    // MARK: - Choosing

    private var opening: some View {
        VStack(spacing: 14) {
            if lesson.isWorking {
                WorkspaceActivityIndicator("Finding the two halves…")
            } else {
                Image(systemName: "square.split.2x1").font(.system(size: 34, weight: .light)).foregroundStyle(Desk.accent)
                    .accessibilityHidden(true)
                Text("Drop a picture that shows a before and an after").font(.system(size: 15, weight: .semibold))
                DeskHint("The halves can sit side by side or one above the other. They can be two copies of a photo, or one photo split by a straight line. Diagonal and curved splits don’t work.")
                    .multilineTextAlignment(.center).frame(maxWidth: 520)
                Button("Choose a Picture…") { choose() }.buttonStyle(DeskButton(primary: true))
                DeskHint("Before and after are separate files? Choose both at once.")
            }
        }
        .frame(maxWidth: .infinity).frame(height: 330).background(Desk.canvas, in: RoundedRectangle(cornerRadius: 6))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = StillMedia.importTypes
        panel.allowsMultipleSelection = true
        panel.message = "Choose one picture that shows the before and the after, or two pictures of the same shot."
        panel.prompt = "Learn"
        panel.chooseWorkspaceURLs { open($0) }
    }

    private func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        failure = nil
        lesson.open(urls) { studio.unusedStyleName($0) }
    }

    // MARK: - Checking

    private func pictures(_ picture: CGImage) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your picture").font(.callout.weight(.medium))
                PairPicture(image: picture, choices: lesson.choices, line: lesson.usesTwoFiles ? nil : { lesson.setLine($0) })
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Check: your style beside the real after")
                    .font(.callout.weight(.medium)).foregroundStyle(Desk.accent)
                ZStack {
                    PairPicture(image: lesson.learned?.check, choices: lesson.choices, styled: true, line: nil)
                    if lesson.isWorking {
                        WorkspaceActivityIndicator("Learning…").padding(10).background(.ultraThinMaterial, in: Capsule())
                    }
                }
            }
        }
    }

    private var controls: some View {
        let layout = lesson.choices.layout
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if lesson.usesTwoFiles {
                    DeskHint("Learning from two separate pictures of the same shot.")
                } else {
                    Picker("Layout", selection: Binding(get: { layout.kind }, set: { lesson.setKind($0) })) {
                        Text("One photo, split").tag(PairLayout.Kind.split)
                        Text("Two copies").tag(PairLayout.Kind.copies)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Layout")
                    Picker("Direction", selection: Binding(get: { layout.sideBySide }, set: { lesson.setSideBySide($0) })) {
                        Text("Side by side").tag(true)
                        Text("Top and bottom").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Direction")
                }
                Spacer()
                Button { lesson.swapSides() } label: { Label("Swap Before and After", systemImage: "arrow.left.arrow.right") }
                    .buttonStyle(DeskButton())
            }
            if !lesson.usesTwoFiles {
                HStack(spacing: 8) {
                    Text("Line").font(.callout.weight(.medium))
                    lineStep(-1, layout.sideBySide ? "chevron.left" : "chevron.up", layout.sideBySide ? "Move the line left" : "Move the line up")
                    Slider(value: Binding(get: { layout.line }, set: { lesson.setLine($0) }), in: StyleLesson.lineRange)
                        .accessibilityLabel("Line position")
                        .accessibilityValue("\(position) from the \(layout.sideBySide ? "left" : "top")")
                    lineStep(1, layout.sideBySide ? "chevron.right" : "chevron.down", layout.sideBySide ? "Move the line right" : "Move the line down")
                    Text(position).font(Desk.mono).foregroundStyle(Desk.muted).frame(width: 46, alignment: .trailing)
                }
            }
        }.disabled(lesson.source == nil)
    }

    private var position: String { lesson.choices.layout.line.formatted(.percent.precision(.fractionLength(1))) }

    private func lineStep(_ direction: Double, _ symbol: String, _ title: String) -> some View {
        Button { lesson.moveLine(by: direction) } label: { Image(systemName: symbol) }
            .buttonStyle(DeskButton()).help(title).accessibilityLabel(title)
    }

    @ViewBuilder private var result: some View {
        if !lesson.isSure {
            note("This is a best guess. Check that the line sits on the join, and move it if it doesn’t.", "questionmark.circle", .orange)
        }
        if let learned = lesson.learned, !lesson.isWorking {
            if lesson.isWeak {
                note("Weak result. The style removes little of the difference on parts it didn’t learn from (\(Self.difference(learned.result))). Check the line, the layout and which side is the before. If both sides of the check look the same, it’s still fine to save.",
                     "exclamationmark.triangle", .orange)
                Toggle("Let me save it anyway", isOn: $lesson.acceptsWeakResult).toggleStyle(DeskToggle()).fixedSize()
            } else {
                note("Ready. On parts it didn’t learn from, the difference fell from \(Self.difference(learned.result)). If the two sides of the check look the same, the style is right.",
                     "checkmark.circle", Desk.accent)
            }
        }
        if lesson.source?.assumedSRGB == true {
            DeskHint("The picture has no colour profile, so it was read as sRGB, as a web browser does.")
        }
    }

    private static func difference(_ result: StyleLearning.Result) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return "\(result.before.formatted(format)) to \(result.after.formatted(format))"
    }

    private func note(_ text: String, _ symbol: String, _ colour: Color) -> some View {
        Label {
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: symbol).foregroundStyle(colour) }
    }

    // MARK: - Saving

    private var buttons: some View {
        let blocked = studio.styleUnavailableReason
        return HStack(spacing: 10) {
            if lesson.source != nil {
                Text("Name").font(.callout.weight(.medium))
                TextField("Style name", text: $lesson.name).textFieldStyle(.roundedBorder).frame(width: 240)
                    .accessibilityLabel("Style name")
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(DeskButton())
            Button("Save as a LUT…") { saveLUT() }
            .buttonStyle(DeskButton()).disabled(!lesson.canSave).help("Save the change between the two pictures as a .cube file for other apps.")
            Button("Save Style") { save(use: false) }
                .buttonStyle(DeskButton(primary: blocked != nil)).disabled(!lesson.canSave)
                .help("Add it to your styles. No photo changes.")
            if blocked == nil {
                Button("Save and Preview on This Photo") { save(use: true) }
                    .buttonStyle(DeskButton(primary: true)).disabled(!lesson.canSave)
                    .help("Add it to your styles and preview it on the open photo. You decide whether to keep it there.")
            }
        }
    }

    private func saveLUT() {
        guard let table = lesson.learned?.cube else { return }
        let name = lesson.name
        studio.saveLUT { LUTFile.make(table, name: name) }
    }

    private func save(use: Bool) {
        do {
            let style = try lesson.save(in: studio)
            studio.status = "Saved the style “\(style.name)”."
            if use { studio.useStyle(style) }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

/// A before-and-after picture with its two sides named, and a line that can be dragged.
struct PairPicture: View {
    let image: CGImage?
    let choices: StyleLesson.Choices
    var styled = false
    /// Nil when the line can't be moved here. The slider under the picture does the same from the keyboard.
    let line: ((Double) -> Void)?

    var body: some View {
        GeometryReader { area in
            ZStack {
                Desk.canvas
                if let image {
                    let size = fitted(image, in: area.size)
                    Image(decorative: image, scale: 1).resizable().interpolation(.medium)
                        .overlay { marks(size) }
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            line?(choices.layout.sideBySide ? drag.location.x / size.width : drag.location.y / size.height)
                        }, including: line == nil ? .none : .all)
                }
            }
        }
        .frame(height: 300).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(styled ? "Check picture" : "Your picture")
        .accessibilityValue("\(name(first: true)) is on the \(choices.layout.sideBySide ? "left" : "top"), \(name(first: false)) on the \(choices.layout.sideBySide ? "right" : "bottom")")
    }

    private func fitted(_ image: CGImage, in area: CGSize) -> CGSize {
        let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
        return CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    }

    private func name(first: Bool) -> String {
        first == choices.beforeFirst ? (styled ? "Before + style" : "Before") : "After"
    }

    private func marks(_ size: CGSize) -> some View {
        let layout = choices.layout, across = layout.sideBySide
        let x = across ? size.width * layout.line : size.width / 2, y = across ? size.height / 2 : size.height * layout.line
        return ZStack {
            if line != nil {
                Rectangle().fill(Desk.accent).frame(width: across ? 2 : size.width, height: across ? size.height : 2)
                    .shadow(color: .black.opacity(0.7), radius: 1).position(x: x, y: y)
                Image(systemName: across ? "arrow.left.and.right" : "arrow.up.and.down")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Desk.canvas)
                    .padding(6).background(Desk.accent, in: Circle()).position(x: x, y: y)
            }
            tag(name(first: true)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The second name sits at the top of its own half, clear of any lettering along the bottom.
            tag(name(first: false)).padding(.top, across ? 0 : size.height * layout.line)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: across ? .topTrailing : .topLeading)
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.65), in: Capsule()).padding(7)
    }
}
