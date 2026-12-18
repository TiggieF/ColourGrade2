import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence

/// A change added to each selected photo's own controls, so a set moves together and keeps its differences (N24).
struct TogetherChange: Equatable {
    var exposure = 0.0
    var warmth = 0.0
    var tint = 0.0
    var contrast = 0.0
    var saturation = 0.0

    var isZero: Bool { self == TogetherChange() }

    /// The photo's controls with the change added, kept inside their ranges.
    func applied(to ops: OpsV1) -> OpsV1 {
        var next = EvenOutMeasure.apply(SIMD3(exposure, warmth, tint), to: ops)
        next.contrast = min(1.5, max(0.5, ops.contrast + contrast))
        next.saturation = min(2, max(0, ops.saturation + saturation))
        return next
    }
}

/// The selected photos' saved grades, and the change being tried on all of them.
struct TogetherSession {
    var recipes: [UUID: RecipeV1]
    var bases: [UUID: UUID]
    var skipped: [String]
    var change = TogetherChange()

    /// The grade each photo would get.
    var proposals: [UUID: RecipeV1] {
        guard !change.isZero else { return [:] }
        return recipes.mapValues { recipe in
            var next = recipe
            next.globalOps = change.applied(to: recipe.globalOps)
            return next
        }
    }
}

extension Studio {
    /// Reads the saved grade of each selected photo. Videos and photos whose grade can't be read are named, not changed.
    func startTogether(_ ids: Set<UUID>) -> TogetherSession {
        var session = TogetherSession(recipes: [:], bases: [:], skipped: [])
        for clip in clips where ids.contains(clip.id) {
            guard mediaLibrary[clip.sourceAssetID]?.mediaKind == .still,
                  let recipe = try? coordinator?.recipe(gradeID: clip.workingGradeID) else {
                session.skipped.append(clipName(clip))
                continue
            }
            session.recipes[clip.id] = recipe
            session.bases[clip.id] = clip.workingGradeID
        }
        return session
    }

    /// Each changed photo gets a new version with this label, made from the version the change was made from.
    /// A photo changed since then is left as it is and named.
    func keepProposals(_ recipes: [UUID: RecipeV1], bases: [UUID: UUID], label: String, done: (Int) -> String)
        -> (kept: Int, changed: [String]) {
        guard let project else { return (0, []) }
        var kept = 0, changed: [String] = []
        perform { state in
            for clip in clips where recipes[clip.id] != nil {
                guard let recipe = recipes[clip.id], bases[clip.id] == clip.workingGradeID else {
                    changed.append(clipName(clip))
                    continue
                }
                let live = try state.project(id: project.id)
                _ = try state.commitManualGrade(projectID: live.id, expectedRevision: live.revision, clipID: clip.id,
                                                baseGradeID: clip.workingGradeID, recipe: recipe, label: label)
                kept += 1
            }
            try refreshProject()
            status = done(kept) + (changed.isEmpty ? "" : " \(changed.joined(separator: ", ")) changed meanwhile and stayed as it was.")
        }
        return (kept, changed)
    }

    func keepTogether(_ session: TogetherSession) -> (kept: Int, changed: [String]) {
        keepProposals(session.proposals, bases: session.bases, label: "Adjusted Together") { kept in
            "Adjusted \(kept) photo\(kept == 1 ? "" : "s") together. Undo works photo by photo."
        }
    }
}

/// Sliders that act on every selected photo at once, shown above the tiles while trying a change.
struct AdjustTogetherBar: View {
    @Bindable var studio: Studio
    @Environment(WorkspaceUI.self) private var ui

    var body: some View {
        if let session = ui.together {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Adjust \(session.recipes.count) photo\(session.recipes.count == 1 ? "" : "s") together").font(.callout.weight(.semibold))
                    Text(session.skipped.isEmpty ? "Each keeps its own grade; the change is added to it."
                         : "Left out: \(session.skipped.prefix(3).joined(separator: ", "))\(session.skipped.count > 3 ? " and \(session.skipped.count - 3) more" : "")")
                        .font(.caption).foregroundStyle(Desk.muted).lineLimit(1)
                }
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    GridRow {
                        slider("Exposure", \.exposure, -2...2, step: 0.05)
                        slider("Warmth", \.warmth, -1...1, step: 0.02)
                        slider("Tint", \.tint, -1...1, step: 0.02)
                    }
                    GridRow {
                        slider("Contrast", \.contrast, -0.5...0.5, step: 0.02)
                        slider("Saturation", \.saturation, -1...1, step: 0.02)
                        Button("Reset") { update { $0 = TogetherChange() } }.buttonStyle(.plain).foregroundStyle(Desk.accent)
                            .disabled(session.change.isZero)
                    }
                }
                Spacer(minLength: 0)
                Button("Discard") { ui.endTogether() }.buttonStyle(DeskButton()).keyboardShortcut(.cancelAction)
                Button("Keep") {
                    _ = studio.keepTogether(session)
                    ui.endTogether()
                }.buttonStyle(DeskButton(primary: true)).disabled(session.change.isZero)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Desk.raised)
        }
    }

    private func update(_ body: (inout TogetherChange) -> Void) {
        guard var session = ui.together else { return }
        body(&session.change)
        ui.together = session
        ui.tiles.proposals = session.proposals
    }

    private func slider(_ name: String, _ path: WritableKeyPath<TogetherChange, Double>, _ range: ClosedRange<Double>, step: Double) -> some View {
        let value = ui.together?.change[keyPath: path] ?? 0
        return HStack(spacing: 6) {
            Text(name).font(.caption).frame(width: 64, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { new in update { $0[keyPath: path] = new } }), in: range, step: step)
                .frame(width: 120).accessibilityLabel(name)
            Text(value == 0 ? "0" : value.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always())))
                .font(.caption.monospacedDigit()).foregroundStyle(Desk.muted).frame(width: 38, alignment: .trailing)
        }
        .contextMenu { Button("Reset \(name)") { update { $0[keyPath: path] = 0 } } }
    }
}
