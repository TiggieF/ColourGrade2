import Foundation
import Observation
import ThemeGradeContracts
import ThemeGradePersistence

/// A restored mask drawing and the exact frame it was drawn on.
struct PendingMaskDrawing {
    let base: DraftJournalEntry.Base
    let values: DraftJournalEntry.Mask
    let frame: ManualMaskFrame
}

/// Mirrors unsaved still, video and mask drafts into the library's draft journal,
/// and offers drafts left by a session that ended before they were saved.
/// A restored draft stays a draft: only Save creates a grade version, and nothing here approves or teaches a theme.
@MainActor
@Observable
final class DraftRecovery {
    struct Offer: Identifiable {
        let recovered: DraftJournal.Recovered
        let title: String
        let detail: String
        let changes: [String]
        /// Why the draft can be viewed but not applied.
        let outdated: String?
        var id: String { recovered.id }
    }

    @ObservationIgnored unowned let studio: Studio
    @ObservationIgnored weak var video: VideoStudio?
    @ObservationIgnored weak var maskEditor: VideoMaskEditor?
    @ObservationIgnored private var journal: DraftJournal?
    private(set) var offers: [Offer] = []
    var presentingOffers = false
    /// Set while the journal cannot be written. Editing continues.
    private(set) var writeIssue: String?
    private(set) var notice: String?
    private var restoredStillClipID: UUID?

    /// Opens this session's journal, offers drafts from sessions that ended, and records current drafts.
    @discardableResult
    static func start(studio: Studio, video: VideoStudio, interval: TimeInterval = 2) -> DraftRecovery {
        if let running = studio.drafts { return running }
        let recovery = DraftRecovery(studio: studio, video: video)
        studio.drafts = recovery
        do {
            recovery.journal = try DraftJournal(root: studio.root, interval: interval) { [weak recovery] error in
                let issue = error.map(Self.writeNote)
                Task { @MainActor in recovery?.writeIssue = issue }
            }
            recovery.offerRecovered()
        } catch {
            recovery.writeIssue = Self.writeNote(error)
        }
        recovery.changed()
        return recovery
    }

    private init(studio: Studio, video: VideoStudio) {
        self.studio = studio
        self.video = video
    }

    nonisolated static func writeNote(_ error: Error) -> String {
        "Unsaved changes are not being backed up. \(error.localizedDescription) Editing continues."
    }

    /// Records the complete set of current drafts. The journal coalesces rapid changes.
    func changed() {
        if restoredStillClipID != nil, studio.draft == nil || studio.clip?.id != restoredStillClipID {
            restoredStillClipID = nil
        }
        journal?.record(snapshot())
    }

    func flush() { journal?.flush() }

    /// Writes pending changes before quitting. Drafts stay in the journal until saved or discarded.
    func close() { journal?.close() }

    var showsRestoredStillActions: Bool {
        restoredStillClipID != nil && studio.draft != nil && studio.clip?.id == restoredStillClipID
    }

    func dismissNotice() { notice = nil }

    func snapshot() -> [DraftJournalEntry] {
        var entries: [String: DraftJournalEntry] = [:]
        func add(_ entry: DraftJournalEntry) { entries[entry.key] = entry }
        if let draft = studio.draft, let recipe = studio.recipe, draft != recipe, let project = studio.project,
           let clip = studio.clip, studio.asset?.mediaKind == .still, draft.clipInstanceID == clip.id,
           // An area's slider saves when it is let go, so only whole-photo changes are kept here.
           draft.globalOps != recipe.globalOps || draft.globalLUT != recipe.globalLUT {
            add(.still(.init(projectID: project.id, projectRevision: project.revision, clipID: clip.id,
                             mappingID: clip.mappingID, baseGradeID: clip.workingGradeID, frameIndexDigest: nil),
                       .init(ops: draft.globalOps, lutStrength: draft.globalLUT?.strength)))
        }
        if let video {
            for draft in video.controlDrafts.values {
                add(.video(.init(projectID: draft.projectID, projectRevision: draft.projectRevision, clipID: draft.clipID,
                                 mappingID: draft.mappingID, baseGradeID: draft.baseGradeID, frameIndexDigest: draft.indexDigest),
                           .init(scope: draft.scope.rawValue, frames: draft.frames, anchor: draft.anchor,
                                 rangeStart: draft.rangeStart, rangeStartWasSet: draft.rangeStartWasSet, rangeEnd: draft.rangeEnd,
                                 exposureTrim: draft.exposureTrim, saturationTrim: draft.saturationTrim,
                                 warmthTrim: draft.warmthTrim, tintTrim: draft.tintTrim,
                                 contrastTrim: draft.contrastTrim)))
            }
            if let pending = video.pendingMaskDrawing { add(.mask(pending.base, pending.values)) }
        }
        if let editor = maskEditor, editor.hasDrawing, let frame = editor.frame, let project = studio.project,
           studio.clips.contains(where: { $0.id == frame.clipID }) {
            add(.mask(.init(projectID: project.id, projectRevision: project.revision, clipID: frame.clipID,
                            mappingID: frame.mappingID, baseGradeID: nil, frameIndexDigest: frame.frameIndexDigest),
                      .init(frame: frame, edits: editor.edits, vertices: editor.vertices, viewport: editor.viewport,
                            featherRadius: editor.featherRadius, name: editor.name, correction: editor.correction)))
        }
        return entries.keys.sorted().compactMap { entries[$0] }
    }

    // MARK: Recovery

    private func offerRecovered() {
        guard let journal else { return }
        let recovery = journal.recover()
        if !recovery.setAside.isEmpty {
            notice = "A damaged draft file was set aside in \(DraftJournal.folderName)/Unreadable."
        } else if recovery.unreadable > 0 {
            notice = "A draft file could not be read. It was left in the \(DraftJournal.folderName) folder."
        }
        offers = recovery.drafts.map(describe)
        presentingOffers = !offers.isEmpty
    }

    /// Restores a draft whose base is unchanged. It stays unsaved until the user saves it.
    func restore(_ offer: Offer) {
        let current = describe(offer.recovered)
        guard current.outdated == nil else {
            replace(offer, with: current)
            return
        }
        do {
            try apply(offer.recovered.entry)
        } catch {
            notice = "These changes could not be restored. \(error.localizedDescription)"
            return
        }
        remove(offer)
        do { try journal?.resolve(offer.recovered) }
        catch { notice = "Restored. The earlier copy could not be cleared, so it may be offered again." }
    }

    func discard(_ offer: Offer) {
        do {
            try journal?.resolve(offer.recovered)
            remove(offer)
        } catch {
            notice = "These changes could not be discarded. \(error.localizedDescription)"
        }
    }

    /// Leaves the remaining drafts for the next launch.
    func decideLater() {
        journal?.releaseRecovered()
        offers = []
        presentingOffers = false
    }

    private func remove(_ offer: Offer) {
        offers.removeAll { $0.id == offer.id }
        if offers.isEmpty { presentingOffers = false }
    }

    private func replace(_ offer: Offer, with current: Offer) {
        guard let index = offers.firstIndex(where: { $0.id == offer.id }) else { return }
        offers[index] = current
    }

    private func apply(_ entry: DraftJournalEntry) throws {
        let base = entry.base
        guard video?.drawingMask != true else { throw ContractError.invalid("Save or discard the mask drawing first.") }
        switch entry.kind {
        case .still:
            guard studio.draft == nil else { throw ContractError.invalid("Save or discard the current unsaved changes first.") }
        case .video, .mask:
            guard let video else { throw ContractError.invalid("The video workspace is not ready.") }
            guard video.controlDrafts[base.clipID] == nil || entry.kind == .mask else {
                throw ContractError.invalid("This clip already has unsaved changes. Save or discard them first.")
            }
            guard video.pendingMaskDrawing == nil || entry.kind == .video else {
                throw ContractError.invalid("Another restored mask drawing is waiting. Save or discard it first.")
            }
        }
        if studio.project?.id != base.projectID { studio.selectProject(base.projectID) }
        if studio.clip?.id != base.clipID { studio.selectClip(base.clipID) }
        guard studio.project?.id == base.projectID, let clip = studio.clip, clip.id == base.clipID else {
            throw ContractError.invalid("The photo or video could not be opened.")
        }
        switch entry.kind {
        case .still:
            guard let values = entry.still, let recipe = studio.recipe, clip.workingGradeID == base.baseGradeID else {
                throw ContractError.invalid("The saved grade changed after these edits.")
            }
            studio.draft = try Self.stillRecipe(values, on: recipe)
            restoredStillClipID = clip.id
            studio.perform { _ in try studio.renderViewer() }
            studio.status = "Restored unsaved changes. Save or discard them."
        case .video:
            video?.restore(try Self.videoDraft(entry))
            video?.status = "Restored unsaved changes. Save or discard them."
        case .mask:
            guard let values = entry.mask, let frame = values.frame(base) else {
                throw ContractError.invalid("The mask drawing could not be read.")
            }
            video?.restore(PendingMaskDrawing(base: base, values: values, frame: frame))
            video?.status = "Restored a mask drawing on frame \(frame.sampleIndex + 1). Turn on Masks to continue it."
        }
    }

    private func describe(_ recovered: DraftJournal.Recovered) -> Offer {
        let entry = recovered.entry
        let state = studio.coordinator
        let clip = try? state?.clip(id: entry.base.clipID)
        let asset = clip.flatMap { try? state?.asset(id: $0.sourceAssetID) }
        let project = try? state?.project(id: entry.base.projectID)
        var outdated = entry.outdatedReason(clip: clip, asset: asset)
        var changes: [String] = []
        switch entry.kind {
        case .still:
            if let values = entry.still {
                let saved = entry.base.baseGradeID.flatMap { try? state?.recipe(gradeID: $0) }
                changes = Self.describe(values, against: saved)
                if outdated == nil, saved.flatMap({ try? Self.stillRecipe(values, on: $0) }) == nil {
                    outdated = "These changes no longer match the saved grade."
                }
            }
        case .video:
            if let values = entry.video {
                changes = [Self.signed("Exposure", values.exposureTrim, unit: " EV"),
                           Self.signed("Saturation", values.saturationTrim)]
                // Newer controls are listed only when moved, so an older draft reads as before.
                for (label, trim) in [("Warmth", values.warmthTrim), ("Tint", values.tintTrim),
                                      ("Contrast", values.contrastTrim)] where trim != 0 {
                    changes.append(Self.signed(label, trim))
                }
                changes.append("Frames \(values.firstFrame + 1)–\(values.endFrame) · \(values.scope)")
            }
            if outdated == nil, (try? Self.videoDraft(entry)) == nil { outdated = "These changes could not be read." }
        case .mask:
            if let values = entry.mask {
                let strokes = values.shapes.count
                changes = ["\(strokes) \(strokes == 1 ? "shape" : "shapes") on frame \(values.sampleIndex + 1)"]
                if !values.name.isEmpty { changes.append("Name: \(values.name)") }
                if values.correction != nil { changes.append("Correction anchor") }
                if outdated == nil, (try? values.edits()) == nil { outdated = "This drawing could not be read." }
            }
        }
        let kind = switch entry.kind { case .still: "Photo"; case .video: "Video"; case .mask: "Mask drawing" }
        let detail = [project?.name ?? "Removed project", kind, Self.edited(entry.savedAt)].compactMap { $0 }
        return Offer(recovered: recovered, title: asset?.name ?? "Missing media", detail: detail.joined(separator: " · "),
                     changes: changes, outdated: outdated)
    }

    static func stillRecipe(_ values: DraftJournalEntry.Still, on saved: RecipeV1) throws -> RecipeV1 {
        var next = saved
        next.globalOps = values.ops
        switch (values.lutStrength, saved.globalLUT) {
        case (nil, nil): break
        case let (strength?, .some): next.globalLUT?.strength = strength
        default: throw ContractError.invalid("These changes no longer match the saved LUT.")
        }
        try next.validated()
        return next
    }

    static func videoDraft(_ entry: DraftJournalEntry) throws -> VideoControlDraft {
        guard let values = entry.video, let scope = VideoStudio.VideoEditScope(rawValue: values.scope),
              let grade = entry.base.baseGradeID, let digest = entry.base.frameIndexDigest,
              values.frames.contains(values.anchor), values.rangeStart >= 0,
              (-8...8).contains(values.exposureTrim), (-2...2).contains(values.saturationTrim),
              (-2...2).contains(values.warmthTrim), (-2...2).contains(values.tintTrim),
              (-1...1).contains(values.contrastTrim) else {
            throw ContractError.invalid("The video changes could not be read.")
        }
        return VideoControlDraft(projectID: entry.base.projectID, clipID: entry.base.clipID, mappingID: entry.base.mappingID,
                                 baseGradeID: grade, indexDigest: digest, scope: scope, frames: values.frames,
                                 anchor: values.anchor, rangeStart: values.rangeStart,
                                 rangeStartWasSet: values.rangeStartWasSet, rangeEnd: values.rangeEnd,
                                 exposureTrim: values.exposureTrim, saturationTrim: values.saturationTrim,
                                 warmthTrim: values.warmthTrim, tintTrim: values.tintTrim,
                                 contrastTrim: values.contrastTrim,
                                 projectRevision: entry.base.projectRevision)
    }

    private static func describe(_ values: DraftJournalEntry.Still, against saved: RecipeV1?) -> [String] {
        let draft = values.ops
        let before = saved?.globalOps
        func line(_ label: String, _ key: KeyPath<OpsV1, Double>, unit: String = "") -> String? {
            let value = draft[keyPath: key]
            guard let before else { return "\(label) \(number(value))\(unit)" }
            let old = before[keyPath: key]
            return old == value ? nil : "\(label) \(number(old)) → \(number(value))\(unit)"
        }
        var lines = [line("Exposure", \.exposureEV, unit: " EV"), line("Warmth", \.warmth), line("Tint", \.tint),
                     line("Contrast", \.contrast), line("Saturation", \.saturation)].compactMap { $0 }
        if before.map({ $0.curve != draft.curve }) ?? true { lines.append("Tone curve") }
        if before.map({ $0.shadowRGB != draft.shadowRGB || $0.highlightRGB != draft.highlightRGB }) ?? true {
            lines.append("Split tone")
        }
        if let strength = values.lutStrength, strength != saved?.globalLUT?.strength {
            lines.append("LUT strength \(number(strength))")
        }
        return lines.isEmpty ? ["No visible change"] : lines
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    private static func signed(_ label: String, _ value: Double, unit: String = "") -> String {
        "\(label) \(value.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always())))\(unit)"
    }

    private static func edited(_ timestamp: String) -> String? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser.date(from: timestamp).map { "edited " + $0.formatted(date: .abbreviated, time: .shortened) }
    }
}

extension VideoStudio {
    /// Puts a restored trim back on its occurrence. It stays a draft until Save.
    func restore(_ draft: VideoControlDraft) {
        controlDrafts[draft.clipID] = draft
        guard canUseSource, let active = activeDraft, active.clipID == draft.clipID else { return }
        scope = active.scope
        rangeStart = active.rangeStart
        rangeStartWasSet = active.rangeStartWasSet
        rangeEnd = active.rangeEnd
        seek(active.anchor)
    }

    /// Holds a restored drawing until the mask editor opens its frame.
    func restore(_ drawing: PendingMaskDrawing) {
        pendingMaskDrawing = drawing
        if canUseSource, clip?.id == drawing.frame.clipID, sourceFrameIndexDigest == drawing.frame.frameIndexDigest {
            seek(drawing.frame.sampleIndex)
        }
    }
}
