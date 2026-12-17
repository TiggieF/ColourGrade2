import SwiftUI
import ThemeGradeContracts
import ThemeGradeMasks

/// Chooses what the sliders below change: the whole photo, or one part of it (N18).
struct AreaList: View {
    let studio: Studio

    var body: some View {
        let items = studio.areaItems
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                DeskHeader("Grade", "square.dashed.inset.filled")
                Spacer()
                Menu {
                    ForEach([PhotoArea.Kind.sky, .subject, .person, .background], id: \.self) { add($0) }
                    Divider()
                    ForEach([PhotoArea.Kind.line, .oval], id: \.self) { add($0) }
                } label: { Label("Add Area", systemImage: "plus") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .disabled(studio.addAreaUnavailableReason != nil)
                    .help(studio.addAreaUnavailableReason ?? "Grade the sky, a person, or any part of the photo by itself")
            }
            VStack(spacing: 3) {
                row(name: "Whole Photo", symbol: "photo", id: nil, pending: false)
                ForEach(items) { item in
                    row(name: item.name, symbol: item.symbol, id: item.id, pending: item.isPending)
                        .contextMenu { Button("Remove \(item.name)") { studio.removeArea(item.id) } }
                }
            }
            if let search = studio.areaSearch {
                WorkspaceActivityIndicator("\(search.label)")
            } else if let notice = studio.areaNotice {
                Label(notice, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if items.isEmpty {
                DeskHint("Add Area grades one part by itself. Sky, Subject and Person are found for you; Fading Line darkens or warms gradually, like a graduated filter.")
            }
        }
    }

    private func add(_ kind: PhotoArea.Kind) -> some View {
        Button { studio.addArea(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
    }

    private func row(name: String, symbol: String, id: UUID?, pending: Bool) -> some View {
        let chosen = studio.selectedAreaID == id
        return Button { studio.selectArea(id) } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(chosen ? Desk.accent : Desk.muted)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
                if pending { Text("No changes yet").font(.caption).foregroundStyle(Desk.muted) }
            }
            .padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity)
            .background(chosen ? Desk.accent.opacity(0.14) : Desk.raised, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(chosen ? Desk.accent.opacity(0.6) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Grade \(name)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// What the chosen area covers and how strongly it applies. Its colour sliders follow below.
struct AreaShapeControls: View {
    let studio: Studio
    let item: AreaItem
    @State private var exact: Bool

    init(studio: Studio, item: AreaItem, showsExactPosition: Bool = false) {
        self.studio = studio
        self.item = item
        _exact = State(initialValue: showsExactPosition)
    }

    var body: some View {
        let area = studio.shownArea?.area
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Toggle("Show on Photo", isOn: Binding(get: { studio.showsAreaTint }, set: { studio.showsAreaTint = $0 }))
                    .help("Tint the part of the photo this area covers")
                Spacer()
                Button("Remove") { studio.removeArea(item.id) }
                    .accessibilityLabel("Remove \(item.name)").help("Remove this area and its adjustments. Undo brings it back.")
            }
            if studio.areaTouchesProtection {
                Label(Studio.protectedAreaNotice, systemImage: "lock").font(.system(size: 12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let area {
                shape(area).disabled(!studio.canReshapeArea)
            } else {
                DeskHint("This area was saved by another tool. Its colours can change, but not its shape.")
            }
            if !item.isPending, let layer = studio.selectedLayer {
                AdjustmentSlider(label: "Amount", value: layer.opacity, scale: .lutStrength,
                                 set: { value in studio.editArea { $0.opacity = value } },
                                 commit: { studio.commitDraft(label: "Amount") })
                    .disabled(studio.areaTouchesProtection)
            }
        }
        .padding(11).background(Desk.raised, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func shape(_ area: PhotoArea) -> some View {
        switch area.kind {
        case .line:
            DeskHint("Drag on the photo from where the effect is full to where it ends. Hold Shift to keep it straight.")
        case .oval:
            DeskHint("Drag on the photo from the middle outward, or move the circles.")
            slider("Edge Softness", area.softness, .place) { $0.softness = $1 }
        case .person where studio.foundPeople > 1:
            Picker("Who", selection: Binding(get: { area.person }, set: { who in studio.setAreaShape { $0.person = who } })) {
                Text("Everyone").tag(0)
                ForEach(1...studio.foundPeople, id: \.self) { Text("Person \($0), from the left").tag($0) }
            }
        case .person, .sky, .subject, .background: EmptyView()
        }
        if area.isDrawn {
            Picker("Keep To", selection: Binding(get: { area.limit }, set: { limit in studio.setAreaShape { $0.limit = limit } })) {
                Text("Everything").tag(PhotoArea.Limit.everywhere)
                Text("The sky").tag(PhotoArea.Limit.sky)
                Text("Around the subject").tag(PhotoArea.Limit.subjectExcluded)
            }.help("Keep this shape on the sky, or off the subject")
        }
        Toggle("Invert", isOn: Binding(get: { area.inverted }, set: { on in studio.setAreaShape { $0.inverted = on } }))
            .help("Grade everything except this area")
        if area.isDrawn {
            DisclosureGroup("Exact Position", isExpanded: $exact) {
                VStack(spacing: 9) { if area.kind == .line { line(area) } else { oval(area) } }.padding(.top, 6)
            }
        }
    }

    private var aspect: Double {
        guard let size = studio.shownArea?.plane.size else { return 1 }
        return Double(size.width) / Double(size.height)
    }

    @ViewBuilder private func line(_ area: PhotoArea) -> some View {
        let now = area.line(aspect: aspect), aspect = aspect
        slider("Middle Across", now.middle.x, .place) {
            $0.setLine(middle: MaskPoint(x: $1, y: now.middle.y), length: now.length, degrees: now.degrees, aspect: aspect)
        }
        slider("Middle Down", now.middle.y, .place) {
            $0.setLine(middle: MaskPoint(x: now.middle.x, y: $1), length: now.length, degrees: now.degrees, aspect: aspect)
        }
        slider("Fade Length", now.length, .place) {
            $0.setLine(middle: now.middle, length: $1, degrees: now.degrees, aspect: aspect)
        }
        slider("Angle", now.degrees, .angle) {
            $0.setLine(middle: now.middle, length: now.length, degrees: $1, aspect: aspect)
        }
    }

    @ViewBuilder private func oval(_ area: PhotoArea) -> some View {
        let rx = abs(area.end.x - area.start.x), ry = abs(area.end.y - area.start.y)
        slider("Middle Across", area.start.x, .place) { Self.place(&$0, x: $1, y: area.start.y, rx: rx, ry: ry) }
        slider("Middle Down", area.start.y, .place) { Self.place(&$0, x: area.start.x, y: $1, rx: rx, ry: ry) }
        slider("Width", min(1, 2 * rx), .place) { Self.place(&$0, x: area.start.x, y: area.start.y, rx: $1 / 2, ry: ry) }
        slider("Height", min(1, 2 * ry), .place) { Self.place(&$0, x: area.start.x, y: area.start.y, rx: rx, ry: $1 / 2) }
    }

    private static func place(_ area: inout PhotoArea, x: Double, y: Double, rx: Double, ry: Double) {
        area.start = MaskPoint(x: x, y: y)
        area.end = MaskPoint(x: x + max(0.01, rx), y: y + max(0.01, ry))
    }

    private func slider(_ label: String, _ value: Double, _ scale: AdjustmentScale,
                        set: @escaping (inout PhotoArea, Double) -> Void) -> some View {
        AdjustmentSlider(label: label, value: value, scale: scale,
                         set: { next in studio.reshapeArea { set(&$0, next) } }, commit: { studio.commitAreaShape() })
    }
}

/// The chosen area on the photo: a tint where it applies, and handles for a line or an oval.
/// The controls in Adjust do the same without a pointer, so VoiceOver skips this.
struct AreaOnPhoto: View {
    let studio: Studio
    let area: PhotoArea?
    let plane: MaskPlane
    let imageWidth: Int
    let imageHeight: Int

    private enum Grip { case start, middle, end, side, fresh }
    @State private var grip: Grip?
    @State private var held: PhotoArea?

    var body: some View {
        GeometryReader { layout in
            let viewport = MaskViewRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
            if let mapping = try? MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: imageWidth,
                                                     orientedSourceHeight: imageHeight) {
                let box = mapping.displayBounds
                ZStack(alignment: .topLeading) {
                    if studio.showsAreaTint, let tint = Self.tint(plane) {
                        Image(decorative: tint, scale: 1).resizable().interpolation(.high)
                            .frame(width: box.width, height: box.height)
                            .position(x: box.x + box.width / 2, y: box.y + box.height / 2)
                            .allowsHitTesting(false)
                    }
                    if let area, area.isDrawn, studio.canReshapeArea {
                        Color.clear.contentShape(Rectangle())
                        guides(area, in: box).clipShape(Frame(box: box)).allowsHitTesting(false)
                        ForEach(Array(Self.grips(area, in: box).enumerated()), id: \.offset) { _, grip in
                            Circle().fill(grip.full ? Color.white : .black.opacity(0.35))
                                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                                .shadow(color: .black.opacity(0.8), radius: 2).frame(width: 15, height: 15)
                                .position(grip.at).allowsHitTesting(false)
                        }
                    }
                }
                .gesture(drag(in: box))
                .allowsHitTesting(area?.isDrawn == true && studio.canReshapeArea)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Frame: Shape {
        let box: MaskViewRect
        func path(in rect: CGRect) -> Path { Path(CGRect(x: box.x, y: box.y, width: box.width, height: box.height)) }
    }

    // MARK: - Drawing

    private static func view(_ point: MaskPoint, _ box: MaskViewRect) -> CGPoint {
        CGPoint(x: box.x + point.x * box.width, y: box.y + point.y * box.height)
    }

    private static func grips(_ area: PhotoArea, in box: MaskViewRect) -> [(grip: Grip, at: CGPoint, full: Bool)] {
        let start = view(area.start, box), end = view(area.end, box)
        if area.kind == .line {
            return [(.start, start, true), (.middle, CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2), false), (.end, end, false)]
        }
        return [(.middle, start, true), (.side, CGPoint(x: end.x, y: start.y), false), (.end, CGPoint(x: start.x, y: end.y), false)]
    }

    /// Full where the solid line runs, half at the dashed one and nothing at the thin one.
    private func guides(_ area: PhotoArea, in box: MaskViewRect) -> some View {
        Canvas { context, _ in
            func stroke(_ path: Path, width: CGFloat, dash: [CGFloat] = []) {
                context.stroke(path, with: .color(.black.opacity(0.55)), style: StrokeStyle(lineWidth: width + 2, dash: dash))
                context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: width, dash: dash))
            }
            let a = Self.view(area.start, box), b = Self.view(area.end, box)
            if area.kind == .line {
                let dx = b.x - a.x, dy = b.y - a.y, length = max(1, hypot(dx, dy)), reach = box.width + box.height
                for (t, width, dash) in [(0.0, 2.0, []), (0.5, 1.2, [7, 5]), (1.0, 1.0, [])] as [(Double, CGFloat, [CGFloat])] {
                    let p = CGPoint(x: a.x + dx * t, y: a.y + dy * t)
                    var path = Path()
                    path.move(to: CGPoint(x: p.x - dy / length * reach, y: p.y + dx / length * reach))
                    path.addLine(to: CGPoint(x: p.x + dy / length * reach, y: p.y - dx / length * reach))
                    stroke(path, width: width, dash: dash)
                }
            } else {
                let rx = abs(b.x - a.x), ry = abs(b.y - a.y), inner = 1 - max(0.02, area.softness)
                for (scale, width, dash) in [(1.0, 1.0, []), (inner, 1.6, [7, 5])] as [(Double, CGFloat, [CGFloat])] where scale > 0.02 {
                    stroke(Path(ellipseIn: CGRect(x: a.x - rx * scale, y: a.y - ry * scale, width: 2 * rx * scale, height: 2 * ry * scale)),
                           width: width, dash: dash)
                }
            }
        }
    }

    /// Red at half strength where the area is full, the usual sign for a selected part.
    static func tint(_ plane: MaskPlane) -> CGImage? {
        let width = plane.size.width, height = plane.size.height, coverage = plane.littleEndianBytes
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        coverage.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<(width * height) {
                let alpha = UInt8((Int(raw[2 * i + 1]) * 128) / 255)
                pixels[4 * i] = UInt8(Int(alpha) * 240 / 255)
                pixels[4 * i + 1] = UInt8(Int(alpha) * 40 / 255)
                pixels[4 * i + 2] = UInt8(Int(alpha) * 50 / 255)
                pixels[4 * i + 3] = alpha
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: - Dragging

    private func drag(in box: MaskViewRect) -> some Gesture {
        DragGesture(minimumDistance: 2).onChanged { value in
            guard let area, area.isDrawn else { return }
            if grip == nil {
                let near = Self.grips(area, in: box).map { ($0.grip, hypot($0.at.x - value.startLocation.x, $0.at.y - value.startLocation.y)) }
                    .min { $0.1 < $1.1 }
                grip = near.flatMap { $0.1 <= 16 ? $0.0 : nil } ?? .fresh
                held = area
            }
            guard let grip, let held else { return }
            let next = Self.moved(held, grip: grip, from: value.startLocation, to: value.location, in: box,
                                  straight: NSEvent.modifierFlags.contains(.shift))
            studio.reshapeArea { $0.start = next.start; $0.end = next.end }
        }.onEnded { _ in
            grip = nil
            held = nil
            studio.commitAreaShape()
        }
    }

    /// Where the ends go. A drag that starts away from every handle draws the shape again.
    private static func moved(_ area: PhotoArea, grip: Grip, from: CGPoint, to: CGPoint, in box: MaskViewRect,
                              straight: Bool) -> (start: MaskPoint, end: MaskPoint) {
        func source(_ point: CGPoint) -> MaskPoint {
            MaskPoint(x: min(1, max(0, (point.x - box.x) / box.width)), y: min(1, max(0, (point.y - box.y) / box.height)))
        }
        /// Turns to the nearest eighth of a circle as seen on screen.
        func held(_ point: CGPoint, around centre: CGPoint) -> CGPoint {
            guard straight else { return point }
            let dx = point.x - centre.x, dy = point.y - centre.y
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * .pi / 4, length = hypot(dx, dy)
            return CGPoint(x: centre.x + cos(angle) * length, y: centre.y + sin(angle) * length)
        }
        let start = view(area.start, box), end = view(area.end, box)
        let shift = CGSize(width: to.x - from.x, height: to.y - from.y)
        switch (area.kind, grip) {
        case (_, .middle):
            let dx = shift.width / box.width, dy = shift.height / box.height
            return (MaskPoint(x: area.start.x + dx, y: area.start.y + dy), MaskPoint(x: area.end.x + dx, y: area.end.y + dy))
        case (.line, .start): return (source(held(to, around: end)), area.end)
        case (.line, .end): return (area.start, source(held(to, around: start)))
        case (.line, _): return (source(from), source(held(to, around: from)))
        case (_, .side): return (area.start, MaskPoint(x: area.start.x + reach(to.x - start.x, box.width), y: area.end.y))
        case (_, .end): return (area.start, MaskPoint(x: area.end.x, y: area.start.y + reach(to.y - start.y, box.height)))
        default:
            let middle = source(from)
            return (middle, MaskPoint(x: middle.x + reach(to.x - from.x, box.width), y: middle.y + reach(to.y - from.y, box.height)))
        }
    }

    private static func reach(_ distance: CGFloat, _ length: Double) -> Double { max(0.01, abs(distance) / length) }
}
