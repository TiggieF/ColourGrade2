import SwiftUI
import ThemeGradePersistence

/// The saved styles in the Match panel (N17).
struct StyleSection: View {
    let studio: Studio
    @Environment(WorkspaceUI.self) private var ui
    @State private var dropping = false

    var body: some View {
        let blocked = studio.styleUnavailableReason
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DeskHeader("Styles", "camera.filters")
                Spacer()
                HelpLink(.styles)
            }
            if studio.styles.isEmpty {
                DeskHint("A style is a saved look you can use on any photo. Learn one from a picture that shows a before and an after.")
            } else {
                DeskHint("Click a style to preview it. It adjusts to how this photo starts.")
                ForEach(studio.styles) { style in
                    StyleRow(studio: studio, style: style, blocked: blocked)
                }
            }
            Button { ui.learnStyle() } label: {
                Label("Learn from a Before and After…", systemImage: "square.split.2x1").frame(maxWidth: .infinity)
            }.buttonStyle(DeskButton()).help("Choose or drop a picture that shows both halves")
            Button { ui.styleName = .init(action: .saveGrade, name: studio.unusedStyleName(studio.clip.map(studio.clipName) ?? "")) } label: {
                Label("Save This Grade as a Style…", systemImage: "plus.square.on.square").frame(maxWidth: .infinity)
            }
            .buttonStyle(DeskButton()).disabled(studio.saveStyleUnavailableReason != nil)
            .help(studio.saveStyleUnavailableReason ?? "Use this photo’s adjustments and LUT on other photos")
        }
        .dropDestination(for: URL.self) { urls, _ in
            ui.learnStyle(from: urls, studio: studio)
            return true
        } isTargeted: { dropping = $0 }
        .modifier(DropHighlight(active: dropping, label: "Drop a before and after to learn its style"))
    }
}

private struct StyleRow: View {
    let studio: Studio
    let style: StyleRecord
    let blocked: String?
    @Environment(WorkspaceUI.self) private var ui
    @State private var picture: NSImage?

    private var previewing: Bool { studio.liveStyle?.style.id == style.id }
    private var used: Bool { !previewing && studio.recipe?.globalLUT?.sha256 == style.lutSHA256 }

    var body: some View {
        HStack(spacing: 6) {
            Button { studio.useStyle(style) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Desk.canvas
                        if let picture { Image(nsImage: picture).resizable().scaledToFill() }
                    }.frame(width: 62, height: 40).clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(style.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            .foregroundStyle(previewing ? Desk.accent : .white)
                        if previewing || used {
                            Text(previewing ? "Previewing" : "On this photo").font(.caption).foregroundStyle(Desk.muted)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(5).background(previewing ? Desk.accent.opacity(0.12) : Desk.raised, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(blocked != nil)
            .help(blocked ?? "Preview “\(style.name)” on this photo")
            .accessibilityLabel("Preview style \(style.name)")
            .accessibilityValue(previewing ? "Previewing" : used ? "On this photo" : "")
            // An image alone would be read as "More" for every style.
            Menu { actions } label: {
                Image(systemName: "ellipsis.circle").accessibilityLabel("Actions for style \(style.name)")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Use on many photos, save as a LUT, rename or remove")
        }
        .contextMenu { actions }
        .task(id: style.thumbnailSHA256) {
            picture = (try? studio.coordinator?.artifact(digest: style.thumbnailSHA256)).flatMap { $0 }.flatMap(NSImage.init(data:))
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Apply to Selected Photos…") {
            ui.media.batchStyle = style.id
            ui.media.sheet = .apply
        }.disabled(!ui.media.allowsBatch(in: studio))
        Button("Save as a LUT (.cube)…") { studio.exportLUT(of: style) }
        Divider()
        Button("Rename…") { ui.styleName = .init(action: .rename(style), name: style.name) }
        Button("Remove…", role: .destructive) { ui.removingStyle = style }
    }
}

/// One decision for a style preview: how strong, adapted or not, then Discard or Keep Style.
struct StyleTray: View {
    let studio: Studio
    let live: LiveStyle

    var body: some View {
        let percent = live.strength.formatted(.percent.precision(.fractionLength(0)))
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Text("Strength").fontWeight(.medium)
                Slider(value: Binding(get: { live.strength }, set: { studio.setStyleStrength($0) }), in: 0...1)
                    .accessibilityLabel("Style strength").accessibilityValue(percent).disabled(studio.bypass)
                Text(percent).font(Desk.mono).foregroundStyle(Desk.accent).frame(width: 44, alignment: .trailing)
                Button("Discard") { studio.discardStyle() }
                    .buttonStyle(DeskButton()).help("Close the preview. Nothing is saved.")
                Button("Keep Style") { studio.keepStyle() }
                    .buttonStyle(DeskButton(primary: true))
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(studio.bypass || studio.draft != nil || studio.isBusy)
                    .help(studio.bypass ? "Show the grade again to keep the style."
                          : "Save the style at \(percent) as a new version (⌘Return). Approving stays a separate step.")
            }
            HStack(spacing: 10) {
                Toggle("Adapt to this photo", isOn: Binding(get: { live.adapts && live.move != nil }, set: { studio.setStyleAdapts($0) }))
                    .toggleStyle(DeskToggle()).fixedSize().disabled(live.move == nil || studio.bypass)
                Text(note).font(.system(size: 12)).foregroundStyle(Desk.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
        }.padding(12).background(Desk.panel)
    }

    private var note: String {
        var text: String
        if live.move == nil {
            text = "This style can’t be compared with this photo, so it is used as it is."
        } else if live.adapts {
            let before = live.base.globalOps, after = live.recipe.globalOps
            let changes = [
                change("exposure", after.exposureEV - before.exposureEV, 2, unit: " EV"),
                change("contrast", (after.contrast - before.contrast) * 100, 0),
                change("saturation", (after.saturation - before.saturation) * 100, 0),
                change("blacks", (after.curve[0] - before.curve[0]) * 100, 0)
            ].compactMap { $0 }
            text = changes.isEmpty ? "This photo already starts like the style’s own picture." : changes.formatted(.list(type: .and)).capitalizedFirst
        } else {
            text = "Used exactly as it was learned."
        }
        if live.base.globalLUT != nil { text += " Replaces the LUT on this photo." }
        return text
    }

    private func change(_ name: String, _ value: Double, _ digits: Int, unit: String = "") -> String? {
        guard abs(value) >= (digits == 0 ? 0.5 : 0.005) else { return nil }
        return "\(name) \(value.formatted(.number.precision(.fractionLength(digits)).sign(strategy: .always())))\(unit)"
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// What the style name prompt is for.
struct StyleNamePrompt {
    enum Action { case saveGrade, rename(StyleRecord) }
    let action: Action
    var name: String

    var title: String { if case .rename = action { "Rename Style" } else { "Save This Grade as a Style" } }
    var message: String {
        if case .rename = action { return "Photos that use this style don’t change." }
        return "The style holds this photo’s adjustments and LUT. Protected areas, regions, Clarity and local contrast stay with the photo."
    }
}

extension WorkspaceUI {
    /// Opens the sheet that learns a style, with the dropped files when there are any.
    func learnStyle(from urls: [URL] = [], studio: Studio? = nil) {
        let lesson = StyleLesson()
        styleLesson = lesson
        if !urls.isEmpty { lesson.open(urls) { studio?.unusedStyleName($0) ?? $0 } }
    }
}

private struct StyleHost: ViewModifier {
    let studio: Studio
    @Environment(WorkspaceUI.self) private var ui

    func body(content: Content) -> some View {
        @Bindable var ui = ui
        content
            .sheet(item: $ui.styleLesson) { LearnStyleSheet(lesson: $0, studio: studio) }
            .alert(ui.styleName?.title ?? "Style", isPresented: Binding(get: { ui.styleName != nil }, set: { if !$0 { ui.styleName = nil } }),
                   presenting: ui.styleName) { prompt in
                TextField("Style name", text: Binding(get: { ui.styleName?.name ?? "" }, set: { ui.styleName?.name = $0 }))
                Button("Save") {
                    let name = ui.styleName?.name ?? prompt.name
                    switch prompt.action {
                    case .saveGrade: studio.saveGradeAsStyle(named: name)
                    case .rename(let style): studio.renameStyle(style, to: name)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.message) }
            .confirmationDialog("Remove “\(ui.removingStyle?.name ?? "")”?", isPresented: Binding(
                get: { ui.removingStyle != nil }, set: { if !$0 { ui.removingStyle = nil } }), titleVisibility: .visible,
                presenting: ui.removingStyle) { style in
                Button("Remove Style", role: .destructive) { studio.removeStyle(style) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("It leaves the list for every project. Photos that already use it keep their look.") }
    }
}

extension View {
    /// The style sheet, the name prompt and the remove question.
    func styles(studio: Studio) -> some View { modifier(StyleHost(studio: studio)) }
}
