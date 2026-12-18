import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia

/// Four versions of the open photo; pick the one you like and four closer ones appear (N27).
@MainActor @Observable final class FourChoicesSession: Identifiable {
    let clipID: UUID
    let base: RecipeV1
    let units: FourChoices.Point
    fileprivate var search: FourChoices
    fileprivate(set) var options: [FourChoices.Point] = []
    fileprivate(set) var pictures: [CGImage] = []
    fileprivate(set) var lastPick: FourChoices.Point?
    fileprivate(set) var lastPicture: CGImage?
    fileprivate(set) var working = false
    var picks: Int { search.picks }

    fileprivate init(clipID: UUID, base: RecipeV1, units: FourChoices.Point) {
        self.clipID = clipID
        self.base = base
        self.units = units
        search = FourChoices(seed: UInt64(truncatingIfNeeded: clipID.hashValue))
    }

    func recipe(_ point: FourChoices.Point) -> RecipeV1 {
        var next = base
        next.globalOps = FourChoices.ops(base.globalOps, point, units: units)
        return next
    }
}

extension Studio {
    /// Starts a search from the open photo's current grade. Nothing is saved until Keep.
    func startFourChoices() -> FourChoicesSession? {
        if let reason = styleUnavailableReason { error = reason; return nil }
        guard let base = recipe, let clip, let sample = preview else { return nil }
        do {
            let tiny = sample.preview(maxEdge: 96)
            let cpu = try ColorRenderer(backend: .cpu)
            var plain = base
            plain.localLayers = []
            plain.appearanceLocks = []
            let lookup = try lut(for: base)
            func render(_ ops: OpsV1) throws -> [Float] {
                var next = plain
                next.globalOps = ops
                return try cpu.render(tiny.rgba, width: tiny.width, height: tiny.height, recipe: next, lut: lookup, viewProfile: .sRGB).rgba
            }
            let shown = try render(base.globalOps)
            let units = try FourChoices.units { step in
                try FourChoices.difference(shown, render(FourChoices.ops(base.globalOps, step, units: .one)))
            }
            let session = FourChoicesSession(clipID: clip.id, base: base, units: units)
            showFourChoices(session)
            return session
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func pickFourChoice(_ index: Int, in session: FourChoicesSession) {
        guard !session.working, session.options.indices.contains(index) else { return }
        session.lastPick = session.options[index]
        session.lastPicture = session.pictures.indices.contains(index) ? session.pictures[index] : nil
        session.search.choose(index, of: session.options)
        showFourChoices(session)
    }

    func restartFourChoices(_ session: FourChoicesSession) {
        guard !session.working else { return }
        session.search = FourChoices(seed: UInt64(truncatingIfNeeded: session.clipID.hashValue &+ session.picks &+ 1))
        session.lastPick = nil
        session.lastPicture = nil
        showFourChoices(session)
    }

    /// Saves the last pick as one new version. It never approves.
    @discardableResult
    func keepFourChoice(_ session: FourChoicesSession) -> Bool {
        guard let point = session.lastPick, clip?.id == session.clipID, recipe == session.base, draft == nil, !isBusy else {
            error = "The photo or its grade changed, so this pick can’t be kept. Start again."
            return false
        }
        commit(session.recipe(point), label: "Four Choices")
        return true
    }

    private func showFourChoices(_ session: FourChoicesSession) {
        guard let sample = preview, let renderer else { return }
        session.options = session.search.options()
        session.working = true
        do {
            let recipes = session.options.map(session.recipe)
            let lookup = try lut(for: session.base)
            let plan = try clip.flatMap { try stillPreviewPlan(for: session.base, gradeID: $0.workingGradeID) }
            Task { [weak self] in
                let pictures = try? await Task.detached(priority: .userInitiated) {
                    try recipes.map { recipe in
                        let frame = try StillGradeFramePlan.render(sample, recipe: recipe, lut: lookup, renderer: renderer, plan: plan)
                        return try StillMedia.displayImage(frame.rgba, width: sample.width, height: sample.height)
                    }
                }.value
                session.pictures = pictures ?? []
                session.working = false
                if pictures == nil { self?.error = "The versions could not be shown." }
            }
        } catch {
            session.working = false
            self.error = error.localizedDescription
        }
    }
}

private extension FourChoices.Point {
    static let one = FourChoices.Point(1, 1, 1, 1)
}

struct FourChoicesSheet: View {
    let studio: Studio
    let session: FourChoicesSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Four Choices").font(.title3.weight(.semibold))
            Text("Click the version you like best, and four closer ones appear. A few picks are usually enough. Nothing is saved until Keep.")
                .font(.callout).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 14) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Array(session.pictures.enumerated()), id: \.offset) { index, picture in
                        Button { studio.pickFourChoice(index, in: session) } label: {
                            Image(decorative: picture, scale: 1).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                        .accessibilityLabel("Version \(index + 1)")
                        .help("Pick version \(index + 1) (key \(index + 1))")
                    }
                }
                .frame(minWidth: 520, minHeight: 360)
                .overlay { if session.working { ProgressView() } }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your pick").font(Desk.micro).foregroundStyle(Desk.muted)
                    if let picture = session.lastPicture {
                        Image(decorative: picture, scale: 1).resizable().scaledToFit().frame(width: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    } else {
                        RoundedRectangle(cornerRadius: 4).fill(Desk.raised).frame(width: 160, height: 106)
                    }
                    Text(session.picks == 0 ? "No picks yet" : "\(session.picks) pick\(session.picks == 1 ? "" : "s")")
                        .font(.callout).foregroundStyle(Desk.muted)
                }
            }
            HStack {
                Button("Start Over") { studio.restartFourChoices(session) }.disabled(session.picks == 0 || session.working)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Keep Your Pick") { if studio.keepFourChoice(session) { dismiss() } }
                    .keyboardShortcut(.defaultAction).disabled(session.lastPick == nil)
            }
        }
        .padding(20)
        .frame(minWidth: 760)
    }
}
