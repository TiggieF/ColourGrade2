import SwiftUI

/// Shows where a still is in Import → Reference → Match → Fine-tune → Export and offers the next step.
struct WorkflowSteps: View {
    let studio: Studio
    @Environment(WorkspaceUI.self) private var ui
    /// Width of the bar. Below `compactWidth` the steps show numbers only, with names as tooltips (N10).
    @State private var width: CGFloat = 0
    static let compactWidth: CGFloat = 620
    private var compact: Bool { width > 0 && width < Self.compactWidth }

    enum Step: Int, CaseIterable {
        case importing, reference, match, adjust, export

        var title: String {
            switch self {
            case .importing: "Import"
            case .reference: "Reference"
            case .match: "Match"
            case .adjust: "Fine-tune"
            case .export: "Export"
            }
        }
    }

    private var labels: [String] { studio.keptVersions.map { $0.label.lowercased() } }
    private var matched: Bool { studio.keptVersions.contains { Studio.isMatchLabel($0.label) } }
    /// A saved style needs no reference.
    private var styled: Bool { studio.keptVersions.contains { $0.label.hasPrefix("Style “") } }
    private var adjusted: Bool { labels.contains { $0.contains("manual") || $0.contains("lut") || $0.contains("reset") } }

    /// The Match panel already shows the primary button, so the bar only repeats it when the panel is out of view.
    private var matchPanelVisible: Bool { ui.showsInspector && ui.stillPage == .match }

    private func done(_ step: Step) -> Bool {
        switch step {
        case .importing: studio.asset != nil
        case .reference: studio.primaryReference != nil || styled
        case .match: matched
        case .adjust: adjusted
        case .export: false
        }
    }

    private var current: Step {
        if !done(.importing) { return .importing }
        if !done(.reference) { return .reference }
        if !done(.match) { return .match }
        return done(.adjust) ? .export : .adjust
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Step.allCases, id: \.self) { step in
                if step != .importing {
                    Image(systemName: "chevron.compact.right").foregroundStyle(Desk.rule).accessibilityHidden(true)
                }
                stepButton(step)
            }
            Spacer(minLength: 10)
            nextAction
        }
        .padding(.horizontal, 13).frame(height: 38).background(Desk.base)
        .background { GeometryReader { proxy in Color.clear.onAppear { width = proxy.size.width }
            .onChange(of: proxy.size.width) { _, new in width = new } } }
        .accessibilityElement(children: .contain).accessibilityLabel("Grading steps")
    }

    private func stepButton(_ step: Step) -> some View {
        let finished = done(step)
        let active = step == current
        return Button { open(step) } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle().fill(finished ? Desk.accent : active ? Desk.accent.opacity(0.16) : Desk.raised)
                    if finished {
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Desk.canvas)
                    } else {
                        Text("\(step.rawValue + 1)").font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(active ? Desk.accent : Desk.muted)
                    }
                }.frame(width: 16, height: 16)
                if !compact || active {
                    Text(step.title).font(.system(size: 12, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.white : Desk.muted).fixedSize()
                }
            }
            .padding(.horizontal, 7).frame(height: 26)
            .background(active ? Desk.raised : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(step == .export ? "\(compact ? "Export: " : "")Export from the Export button when the photo looks right"
              : compact ? "Step \(step.rawValue + 1): \(step.title)" : "Go to \(step.title)")
        .accessibilityLabel("Step \(step.rawValue + 1), \(step.title)")
        .accessibilityValue(finished ? "Done" : active ? "Current step" : "Not started")
    }

    @ViewBuilder private var nextAction: some View {
        if studio.liveStyle != nil {
            hint("Next: keep or discard this style, below the photo", short: "Keep or discard this style")
        } else if studio.liveLook != nil || (studio.liveMatchGradeID != nil && !studio.candidates.isEmpty) {
            hint("Next: keep or discard this match, below the photo", short: "Keep or discard this match")
        } else {
            stepAction
        }
    }

    @ViewBuilder private var stepAction: some View {
        switch current {
        case .importing: EmptyView()
        case .reference:
            if matchPanelVisible {
                hint("Next: choose a reference in the Match panel", short: "Next: choose a reference")
            } else {
                hint("Next: choose a photo with the look you want", short: "Next: choose a reference")
                Button("Choose Reference…") { studio.pickStill(asReference: true) }
                    .buttonStyle(DeskButton(primary: true)).disabled(studio.project == nil || studio.isBusy)
            }
        case .match:
            if matchPanelVisible {
                hint("Next: choose Match to Reference in the Match panel", short: "Next: match it")
            } else {
                hint("Next: match your photo to the reference", short: "Next: match it")
                Button("Match to Reference") { ui.stillPage = .match; studio.fitSelectedReference() }
                    .buttonStyle(DeskButton(primary: true)).disabled(!studio.canFitStillReference || studio.reference == nil)
            }
        case .adjust, .export:
            // Export lives in the toolbar; the bar only points there instead of repeating it.
            hint(current == .adjust ? "Next: fine-tune if you like, then Export in the toolbar" : "Ready: use Export in the toolbar",
                 short: current == .adjust ? "Fine-tune, then export" : "Ready to export")
            if current == .adjust && !(ui.showsInspector && ui.stillPage == .adjust) {
                Button("Fine-tune…") { ui.showsInspector = true; ui.stillPage = .adjust }
                    .buttonStyle(DeskButton()).help("Open the Adjust panel")
            }
        }
    }

    /// Uses the long hint when it fits, then the short one, then nothing, so it never truncates.
    private func hint(_ text: String, short: String) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(text).fixedSize()
            Text(short).fixedSize()
            Color.clear.frame(width: 0, height: 0)
        }
        .font(.system(size: 12)).foregroundStyle(Desk.muted)
        .layoutPriority(-1)
    }

    private func open(_ step: Step) {
        switch step {
        case .importing: studio.pickStill()
        case .reference:
            ui.stillPage = .match
            if studio.primaryReference == nil { studio.pickStill(asReference: true) }
        case .match: ui.stillPage = .match
        case .adjust: ui.stillPage = .adjust
        case .export: break
        }
    }
}
