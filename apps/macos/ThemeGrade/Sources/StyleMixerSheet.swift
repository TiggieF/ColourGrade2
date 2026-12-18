import SwiftUI
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Two to four styles at the corners of a square, and a dot between them that mixes their tables (N27).
struct StyleMixerSheet: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var corners: [UUID?] = [nil, nil, nil, nil]
    @State private var dot = CGPoint(x: 0.5, y: 0.5)
    @State private var name = ""
    @State private var picture: StylePicture?
    @State private var shown: CGImage?
    @State private var mixed: CubeLUT?
    @State private var work: Task<Void, Never>?

    private static let cornerNames = ["Top left", "Top right", "Bottom left", "Bottom right"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mix Styles").font(.title3.weight(.semibold))
            Text("Put styles in the corners and drag the dot between them. An empty corner means no change, so it also lightens the mix.")
                .font(.callout).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 6) {
                    HStack { cornerPicker(0); Spacer(); cornerPicker(1) }
                    pad.frame(width: 280, height: 280)
                    HStack { cornerPicker(2); Spacer(); cornerPicker(3) }
                }
                .frame(width: 280)
                Group {
                    if let shown {
                        Image(decorative: shown, scale: 1).resizable().scaledToFit()
                    } else {
                        Rectangle().fill(Desk.raised).overlay { Text("Open a photo to see the mix").foregroundStyle(Desk.muted) }
                    }
                }
                .frame(width: 420, height: 300)
            }
            HStack {
                TextField("Name", text: $name).frame(width: 220)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save as Style") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(mixed == nil || corners.compactMap { $0 }.count < 2 || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Saves the mix as an ordinary style, which you can rename or remove")
            }
        }
        .padding(20)
        // Every part has a fixed size, so the sheet never grows past the window.
        .frame(width: 760)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            corners = Array(studio.styles.prefix(4).map(\.id)) + Array(repeating: nil, count: max(0, 4 - studio.styles.count))
            picture = Self.picture(studio.resultImage)
            name = studio.unusedStyleName("Mix")
            remix()
        }
        .onDisappear { work?.cancel() }
    }

    private func cornerPicker(_ index: Int) -> some View {
        Picker(Self.cornerNames[index], selection: Binding(get: { corners[index] }, set: { corners[index] = $0; remix() })) {
            Text("None").tag(UUID?.none)
            ForEach(studio.styles) { Text($0.name).tag(UUID?.some($0.id)) }
        }
        .labelsHidden().frame(width: 130).accessibilityLabel(Self.cornerNames[index])
    }

    private var pad: some View {
        GeometryReader { box in
            let side = box.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Desk.raised)
                RoundedRectangle(cornerRadius: 6).stroke(Desk.muted.opacity(0.4))
                Circle().fill(Desk.accent).frame(width: 16, height: 16)
                    .position(x: dot.x * side, y: dot.y * side)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                dot = CGPoint(x: min(1, max(0, value.location.x / side)), y: min(1, max(0, value.location.y / side)))
                remix()
            })
            .accessibilityElement()
            .accessibilityLabel("Mix position")
            .accessibilityValue(Text("\(Int(dot.x * 100)) percent across, \(Int(dot.y * 100)) percent down"))
            .accessibilityAdjustableAction { direction in
                dot.x = min(1, max(0, dot.x + (direction == .increment ? 0.1 : -0.1)))
                remix()
            }
        }
    }

    private func remix() {
        work?.cancel()
        let tables = corners.map { id in id.flatMap { id in studio.styles.first { $0.id == id } }.flatMap { try? studio.styleCube($0) } }
        let weights = StyleMix.weights(x: dot.x, y: dot.y)
        let picture = picture
        work = Task {
            let made = await Task.detached(priority: .userInitiated) { () -> (CubeLUT, CGImage?)? in
                guard let cube = try? StyleMix.mix(tables, weights: weights) else { return nil }
                return (cube, try? picture?.graded(with: cube).displayImage())
            }.value
            guard !Task.isCancelled, let made else { return }
            mixed = made.0
            shown = made.1
        }
    }

    private func save() {
        guard let mixed else { return }
        do {
            let thumbnail = try (picture ?? StylePicture(rgba: [0.5, 0.5, 0.5, 1], width: 1, height: 1)).thumbnail(with: mixed)
            let style = try studio.addStyle(named: studio.unusedStyleName(name.trimmingCharacters(in: .whitespaces)), cube: mixed,
                                            thumbnail: thumbnail, details: .init(origin: "mix", start: [], startVersion: ""))
            studio.status = "Saved the mix as “\(style.name)”."
            dismiss()
        } catch {
            studio.error = error.localizedDescription
        }
    }

    /// The photo as it is shown now, as plain pixels for the preview.
    static func picture(_ image: CGImage?) -> StylePicture? {
        guard let image else { return nil }
        let scale = min(1, 640 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let rgba = bytes.enumerated().map { $0.offset % 4 == 3 ? Float(1) : Float($0.element) / 255 }
        return StylePicture(rgba: rgba, width: width, height: height)
    }
}
