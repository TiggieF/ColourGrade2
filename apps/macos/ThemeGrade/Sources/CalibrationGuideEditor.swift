import AppKit
import SwiftUI
import ThemeGradeCore

/// Existing guides preview live. A new pair stays out of the LUT until both
/// samples have been chosen and the creator adds it.
struct CalibrationGuideEditor: View {
    @Binding var mix: CalibrationMix
    var sampling: Binding<Bool>?
    @State private var selected = 0
    @State private var draft: Draft?

    private typealias RGB = SIMD3<Double>

    private struct Draft {
        var from: RGB?
        var to: RGB?
    }

    private var canAdd: Bool { mix.guides.count < CalibrationMix.maximumGuideCount }
    private var index: Int { min(selected, max(0, mix.guides.count - 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                DeskCaption("Colour guides")
                Spacer()
                Text("\(mix.guides.count) / \(CalibrationMix.maximumGuideCount)")
                    .font(Desk.mono).foregroundStyle(Desk.muted)
                    .accessibilityLabel("\(mix.guides.count) of \(CalibrationMix.maximumGuideCount) colour guides")
            }
            if let draft {
                wells(from: draft.from, to: draft.to, editing: nil)
                HStack {
                    Button("Discard") { finish() }.buttonStyle(DeskButton())
                    Button("Add pair") {
                        guard canAdd, let from = draft.from, let to = draft.to else { return }
                        selected = mix.guides.count
                        mix.guides.append(.init(from: from, to: to))
                        finish()
                    }
                    .buttonStyle(DeskButton(selected: true))
                    .disabled(!canAdd || draft.from == nil || draft.to == nil)
                }
                note("Sample the LUT input and the reference.")
            } else if mix.guides.isEmpty {
                Button { begin() } label: {
                    Label("Add colour guide", systemImage: "plus")
                }.buttonStyle(DeskButton())
                note("Pair up to four shades, such as sky, skin, fabric and foliage. Protected colours take priority.")
            } else {
                HStack(spacing: 6) {
                    ForEach(mix.guides.indices, id: \.self) { i in
                        let guide = mix.guides[i]
                        Button { selected = i } label: {
                            HStack(spacing: 1) {
                                colour(guide.from)
                                colour(guide.to)
                            }
                            .frame(width: 34, height: 18)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .padding(2)
                            .overlay(RoundedRectangle(cornerRadius: 5)
                                .stroke(index == i ? Desk.accent : Desk.rule, lineWidth: 1.5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Colour guide \(i + 1)")
                        .accessibilityValue("\(hex(guide.from)) to \(hex(guide.to))")
                        .accessibilityAddTraits(index == i ? .isSelected : [])
                        .help("Edit guide \(i + 1) · \(hex(guide.from)) → \(hex(guide.to))")
                    }
                    Button { begin() } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add colour guide").help("Add colour guide")
                        .disabled(!canAdd)
                }
                let guide = mix.guides[index]
                HStack(spacing: 5) {
                    wells(from: guide.from, to: guide.to, editing: index)
                    Spacer(minLength: 0)
                    Button {
                        let removed = index
                        mix.guides.remove(at: removed)
                        selected = min(removed, max(0, mix.guides.count - 1))
                    } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Remove colour guide \(index + 1)").help("Remove selected guide")
                }
                note("Edit a pair to update nearby shades.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: sampling?.wrappedValue) { _, active in
            if active == false { draft = nil }
        }
    }

    private func begin() {
        guard canAdd else { return }
        draft = Draft()
        sampling?.wrappedValue = true
    }

    private func finish() {
        draft = nil
        sampling?.wrappedValue = false
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func colour(_ rgb: RGB) -> Color {
        Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z)
    }

    private func hex(_ rgb: RGB) -> String {
        String(format: "#%02X%02X%02X", Int((rgb.x * 255).rounded()),
               Int((rgb.y * 255).rounded()), Int((rgb.z * 255).rounded()))
    }

    private func wells(from: RGB?, to: RGB?, editing: Int?) -> some View {
        HStack(spacing: 7) {
            well("From", rgb: from, editing: editing, source: true)
            Image(systemName: "arrow.right").foregroundStyle(Desk.muted)
            well("To", rgb: to, editing: editing, source: false)
        }.font(.callout).id(editing)
    }

    private func well(_ title: String, rgb: RGB?, editing: Int?, source: Bool) -> some View {
        ColorPicker(title, selection: Binding(get: {
            colour(rgb ?? RGB(repeating: 0.5))
        }, set: { value in
            guard let c = NSColor(value).usingColorSpace(.sRGB) else { return }
            func unit(_ x: CGFloat) -> Double { Double(min(1, max(0, x))) }
            let colour = RGB(unit(c.redComponent), unit(c.greenComponent), unit(c.blueComponent))
            if let editing {
                // The system colour panel may outlive a deleted or deselected row.
                guard draft == nil, editing == index, mix.guides.indices.contains(editing) else { return }
                if source { mix.guides[editing].from = colour }
                else { mix.guides[editing].to = colour }
            } else if source { draft?.from = colour }
            else { draft?.to = colour }
        }), supportsOpacity: false)
        .accessibilityLabel(source ? "Guide input colour" : "Guide reference colour")
        .accessibilityValue(rgb.map(hex) ?? "Choose a colour")
        .help(rgb.map(hex) ?? "Choose a colour")
    }
}
