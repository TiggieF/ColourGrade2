import SwiftUI
import ThemeGradeContracts

/// How an Adjust control reads (N12). Warmth, tint, contrast and saturation read −100 to +100 with
/// 0 as neutral; exposure stays in EV; LUT strength reads as a percentage.
struct AdjustmentScale: Sendable {
    enum Kind: Sendable {
        case centered(span: Double)
        case exposure
        case percent
        case degrees
    }

    let kind: Kind
    let bounds: ClosedRange<Double>
    let neutral: Double

    static let exposure = AdjustmentScale(kind: .exposure, bounds: -4...4, neutral: 0)
    static let warmth = centered(neutral: 0, span: 1)
    static let tint = centered(neutral: 0, span: 1)
    static let contrast = centered(neutral: 1, span: 0.5)
    static let saturation = centered(neutral: 1, span: 1)
    static let lutStrength = AdjustmentScale(kind: .percent, bounds: 0...1, neutral: 1)
    static let amount = AdjustmentScale(kind: .percent, bounds: 0...1, neutral: 0)

    /// Where something sits across or down the photo, or how far it reaches, as a share of the photo.
    static let place = AdjustmentScale(kind: .percent, bounds: 0...1, neutral: 0.5)
    static let angle = AdjustmentScale(kind: .degrees, bounds: -180...180, neutral: 0)
    /// Crop and straighten (N33).
    static let straighten = AdjustmentScale(kind: .degrees, bounds: -45...45, neutral: 0)
    static let cropSize = AdjustmentScale(kind: .percent, bounds: 0.1...1, neutral: 1)

    static func centered(neutral: Double, span: Double) -> AdjustmentScale {
        AdjustmentScale(kind: .centered(span: span), bounds: (neutral - span)...(neutral + span), neutral: neutral)
    }

    /// The number shown for a stored value.
    func reading(_ value: Double) -> Double {
        switch kind {
        case .centered(let span): (value - neutral) / span * 100
        case .exposure, .degrees: value
        case .percent: value * 100
        }
    }

    /// The stored value for a number shown, kept within the control's range.
    func value(forReading reading: Double) -> Double {
        let raw: Double = switch kind {
        case .centered(let span): neutral + reading / 100 * span
        case .exposure, .degrees: reading
        case .percent: reading / 100
        }
        return min(bounds.upperBound, max(bounds.lowerBound, raw))
    }

    func text(_ value: Double) -> String {
        let shown = reading(value)
        switch kind {
        case .centered:
            let whole = Int(shown.rounded())
            return whole > 0 ? "+\(whole)" : whole < 0 ? "−\(-whole)" : "0"
        case .exposure:
            let rounded = (shown * 100).rounded() / 100
            let digits = abs(rounded).formatted(.number.precision(.fractionLength(2)))
            return (rounded > 0 ? "+" : rounded < 0 ? "−" : "") + digits + " EV"
        case .percent:
            return "\(Int(shown.rounded()))%"
        case .degrees:
            return "\(Int(shown.rounded()))°"
        }
    }

    /// The value for typed text such as "+25", "−40", "0.5 EV" or "80%", or nil when it isn't a number.
    func value(typed text: String) -> Double? {
        var cleaned = text.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "+", with: "")
        for unit in ["EV", "ev", "%", "°"] { cleaned = cleaned.replacingOccurrences(of: unit, with: "") }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let number = Double(cleaned), number.isFinite else { return nil }
        return value(forReading: number)
    }
}

/// A slider that reads in plain units. Click the number to type one; double-click the name to reset.
struct AdjustmentSlider: View {
    let label: String
    let value: Double
    let scale: AdjustmentScale
    var track: Gradient?
    let set: (Double) -> Void
    let commit: () -> Void

    @State private var typing = false
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                    .onTapGesture(count: 2) { reset() }
                    .help("Double-click to reset \(label.lowercased()) to \(scale.text(scale.neutral))")
                Spacer()
                if typing {
                    TextField(label, text: $typed)
                        .labelsHidden().textFieldStyle(.roundedBorder).font(Desk.mono)
                        .multilineTextAlignment(.trailing).frame(width: 84)
                        .focused($focused)
                        .onSubmit { finishTyping(apply: true) }
                        .onExitCommand { finishTyping(apply: false) }
                        .onChange(of: focused) { if !focused && typing { finishTyping(apply: true) } }
                } else {
                    Button(scale.text(value)) {
                        typed = scale.text(value)
                        typing = true
                        focused = true
                    }
                    .buttonStyle(.plain).font(Desk.mono).foregroundStyle(Desk.accent)
                    .help("Click to type a value")
                    .accessibilityLabel("Type a value for \(label)")
                }
            }.font(.subheadline)
            Slider(value: Binding(get: { value }, set: { set($0) }), in: scale.bounds, onEditingChanged: { dragging in
                if !dragging { commit() }
            })
            .accessibilityLabel(label)
            .accessibilityValue(scale.text(value))
            .accessibilityAction(named: "Reset") { reset() }
            if let track {
                Capsule().fill(LinearGradient(gradient: track, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 3).padding(.horizontal, 3).opacity(0.85)
                    .accessibilityHidden(true)
            }
        }
    }

    private func reset() {
        guard value != scale.neutral else { return }
        set(scale.neutral)
        commit()
    }

    private func finishTyping(apply: Bool) {
        typing = false
        guard apply, let next = scale.value(typed: typed), next != value else { return }
        set(next)
        commit()
    }
}

extension Gradient {
    /// Blue to yellow, the direction warmth moves colour.
    static let warmth = Gradient(colors: [Color(red: 0.3, green: 0.55, blue: 1), Color(white: 0.75), Color(red: 1, green: 0.82, blue: 0.25)])
    /// Green to magenta, the direction tint moves colour.
    static let tint = Gradient(colors: [Color(red: 0.3, green: 0.8, blue: 0.35), Color(white: 0.75), Color(red: 0.9, green: 0.35, blue: 0.85)])
    /// Every hue a split-tone colour can take, matching `SplitTone.offsets`.
    static let hues = Gradient(colors: stride(from: 0.0, through: 360, by: 30).map { hue in
        let offsets = SplitTone.offsets(hue: hue, amount: 1)
        return Color(red: 0.5 + 4 * offsets[0], green: 0.5 + 4 * offsets[1], blue: 0.5 + 4 * offsets[2])
    })
}

/// The five-point tone curve, kept in order (N12).
enum ToneCurve {
    static let inputs: [Double] = [0, 0.25, 0.5, 0.75, 1]

    /// Moves one point, keeping it between its neighbours and within 0…1.
    static func moving(_ curve: [Double], point index: Int, to value: Double) -> [Double] {
        guard curve.indices.contains(index) else { return curve }
        var next = curve
        let lower = index == 0 ? 0 : curve[index - 1]
        let upper = index == curve.count - 1 ? 1 : curve[index + 1]
        next[index] = min(upper, max(lower, min(1, max(0, value))))
        return next
    }

    /// The point a drag starting at this input position moves.
    static func point(nearInput x: Double) -> Int {
        min(inputs.count - 1, max(0, Int((x * Double(inputs.count - 1)).rounded())))
    }
}

/// A small curve you drag. Each point moves up and down and stays between its neighbours.
struct CurveEditor: View {
    let curve: [Double]
    let set: ([Double]) -> Void
    let commit: () -> Void
    @State private var dragging: Int?

    var body: some View {
        GeometryReader { box in
            let size = box.size
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let frame = CGRect(origin: .zero, size: size)
                    context.fill(Path(roundedRect: frame, cornerRadius: 6), with: .color(Desk.canvas))
                    var grid = Path()
                    for step in 1..<4 {
                        let t = CGFloat(step) / 4
                        grid.move(to: CGPoint(x: t * size.width, y: 0)); grid.addLine(to: CGPoint(x: t * size.width, y: size.height))
                        grid.move(to: CGPoint(x: 0, y: t * size.height)); grid.addLine(to: CGPoint(x: size.width, y: t * size.height))
                    }
                    context.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)
                    var neutral = Path()
                    neutral.move(to: CGPoint(x: 0, y: size.height)); neutral.addLine(to: CGPoint(x: size.width, y: 0))
                    context.stroke(neutral, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    var line = Path()
                    for (index, point) in points(in: size).enumerated() {
                        if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    }
                    context.stroke(line, with: .color(Desk.accent), lineWidth: 2)
                    for (index, point) in points(in: size).enumerated() {
                        let radius: CGFloat = index == dragging ? 6 : 4.5
                        context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                            width: radius * 2, height: radius * 2)), with: .color(.white))
                    }
                }
                ForEach(0..<min(curve.count, ToneCurve.inputs.count), id: \.self) { index in
                    let point = points(in: size)[index]
                    Color.clear.frame(width: 18, height: 18)
                        .position(point)
                        .accessibilityElement()
                        .accessibilityLabel("Curve point \(index + 1)")
                        .accessibilityValue("\(Int((curve[index] * 100).rounded())) percent")
                        .accessibilityAdjustableAction { direction in
                            let step = direction == .increment ? 0.01 : -0.01
                            set(ToneCurve.moving(curve, point: index, to: curve[index] + step))
                            commit()
                        }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard size.width > 0, size.height > 0 else { return }
                    let index = dragging ?? ToneCurve.point(nearInput: drag.startLocation.x / size.width)
                    dragging = index
                    set(ToneCurve.moving(curve, point: index, to: 1 - drag.location.y / size.height))
                }
                .onEnded { _ in
                    dragging = nil
                    commit()
                })
        }
        .frame(height: 150)
        .help("Drag a point up to brighten that part of the tone range, or down to darken it")
    }

    private func points(in size: CGSize) -> [CGPoint] {
        zip(ToneCurve.inputs, curve).map { CGPoint(x: $0 * size.width, y: (1 - $1) * size.height) }
    }
}

/// Split tone as a hue and an amount for shadows and for highlights (N12). Each maps onto the recipe's
/// colour offsets, which stay within ±0.1 per channel and add up to zero, so brightness is unchanged.
enum SplitTone {
    static let limit = 0.1

    /// The colour offsets for a hue in degrees and an amount from 0 to 1.
    static func offsets(hue: Double, amount: Double) -> [Double] {
        let size = min(1, max(0, amount)) * limit
        let angle = hue * .pi / 180
        // Adding zero turns −0 into 0, so an untouched amount saves exactly the neutral offsets.
        return [0.0, 2 * .pi / 3, 4 * .pi / 3].map { size * cos(angle - $0) + 0 }
    }

    /// The hue and amount closest to some offsets, or nil for none.
    static func hueAndAmount(_ offsets: [Double]) -> (hue: Double, amount: Double)? {
        guard offsets.count == 3 else { return nil }
        let x = (2 * offsets[0] - offsets[1] - offsets[2]) / 3
        let y = (offsets[1] - offsets[2]) / 3.0.squareRoot()
        let size = (x * x + y * y).squareRoot()
        guard size > 1e-9 else { return nil }
        var hue = atan2(y, x) * 180 / .pi
        if hue < 0 { hue += 360 }
        return (hue, min(1, size / limit))
    }
}

/// Hue and amount sliders for the shadows or the highlights.
struct SplitToneControls: View {
    let title: String
    let offsets: [Double]
    @Binding var lastHue: Double
    let set: ([Double]) -> Void
    let commit: () -> Void

    var body: some View {
        let current = SplitTone.hueAndAmount(offsets)
        let hue = current?.hue ?? lastHue
        let amount = current?.amount ?? 0
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium))
            HStack {
                Text("Hue")
                Spacer()
                Text("\(Int(hue.rounded()))°").font(Desk.mono).foregroundStyle(Desk.accent)
            }.font(.subheadline)
            Slider(value: Binding(get: { hue }, set: { next in
                lastHue = next
                set(SplitTone.offsets(hue: next, amount: amount))
            }), in: 0...360, onEditingChanged: { if !$0 { commit() } })
            .accessibilityLabel("\(title) hue").accessibilityValue("\(Int(hue.rounded())) degrees")
            Capsule().fill(LinearGradient(gradient: .hues, startPoint: .leading, endPoint: .trailing))
                .frame(height: 3).padding(.horizontal, 3).accessibilityHidden(true)
            AdjustmentSlider(label: "Amount", value: amount, scale: .amount,
                             set: { set(SplitTone.offsets(hue: hue, amount: $0)) }, commit: commit)
        }
        .onAppear { if let current { lastHue = current.hue } }
    }
}
