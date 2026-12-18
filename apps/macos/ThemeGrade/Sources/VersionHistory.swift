import CoreGraphics
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

/// One row of the History list: a single version, or several slider saves folded together (N11).
struct VersionGroup: Identifiable, Equatable {
    /// Newest first. The first version is the one the row shows.
    let versions: [GradeRecord]
    var id: UUID { versions[0].id }
    var latest: GradeRecord { versions[0] }
    var isFolded: Bool { versions.count > 1 }

    /// Folds runs of slider saves, where each save was made from the one before it, into one row.
    static func group(_ versions: [GradeRecord]) -> [VersionGroup] {
        var groups: [VersionGroup] = []
        var run: [GradeRecord] = []
        func flush() {
            if !run.isEmpty { groups.append(VersionGroup(versions: run)) }
            run = []
        }
        for version in versions {
            if let last = run.last, isSliderSave(last), isSliderSave(version), last.parentID == version.id {
                run.append(version)
            } else {
                flush()
                run = [version]
            }
        }
        flush()
        return groups
    }

    /// A manual save from the Adjust panel. Resetting and pasting a grade stay rows of their own.
    static func isSliderSave(_ version: GradeRecord) -> Bool {
        version.provenance == "manual" && version.label != "Reset adjustments" && version.label != Studio.pastedGradeLabel
    }
}

extension GradeRecord {
    /// The time the version was saved, from its RFC 3339 timestamp.
    var savedAt: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: createdAt) ?? ISO8601DateFormatter().date(from: createdAt)
    }
}

extension Studio {
    /// A small picture of a saved version of the open photo, rendered once and kept: versions never change.
    func versionThumbnail(_ id: UUID) -> CGImage? {
        if let image = versionThumbnails[id] { return image }
        guard let coordinator, let renderer, let preview, let clip else { return nil }
        do {
            let recipe = try coordinator.recipe(gradeID: id)
            guard recipe.clipInstanceID == clip.id else { return nil }
            let sample: StillImage
            if let cached = thumbnailSample, cached.sourceDigest == preview.sourceDigest {
                sample = cached
            } else {
                sample = preview.preview(maxEdge: 112)
                thumbnailSample = sample
            }
            let plan = try recipe.hasSpatialEdits ? StillGradeFramePlan.load(recipe: recipe, gradeID: id, state: coordinator) : nil
            let frame = try StillGradeFramePlan.render(sample, recipe: recipe, lut: lut(for: recipe), renderer: renderer, plan: plan)
            let image = try StillMedia.displayImage(frame.rgba, width: sample.width, height: sample.height)
            versionThumbnails[id] = image
            return image
        } catch {
            return nil
        }
    }
}

/// The versions of the open photo: what was used, with slider saves folded, and previews that were never kept.
struct VersionHistory: View {
    let studio: Studio
    @State private var expanded: Set<UUID> = []
    @State private var showsTried = false

    /// What can be done with every version at once, for the menu in the header.
    struct Cleaning: View {
        let studio: Studio

        var body: some View {
            let others = studio.versionsBesidesCurrent.map(\.id), tried = studio.triedVersions.filter(studio.canRemoveVersion).map(\.id)
            Menu {
                Button("Keep Only the Current Version") { studio.removeVersions(others) }.disabled(others.isEmpty)
                Button("Delete Previews You Didn’t Keep") { studio.removeVersions(tried) }.disabled(tried.isEmpty)
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Tidy up versions") }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(others.isEmpty && tried.isEmpty || studio.isBusy)
                .help("Delete versions you don’t need. The original always stays.")
        }
    }

    var body: some View {
        let groups = VersionGroup.group(studio.keptVersions)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(groups) { group in
                row(group.latest, foldedCount: group.isFolded ? group.versions.count : nil, groupID: group.id,
                    removes: group.isFolded ? group.versions : nil)
                if group.isFolded && expanded.contains(group.id) {
                    ForEach(group.versions.dropFirst(), id: \.id) { version in
                        row(version, foldedCount: nil, groupID: nil).padding(.leading, 18)
                    }
                }
            }
            let tried = studio.triedVersions
            if !tried.isEmpty {
                DisclosureGroup(isExpanded: $showsTried) {
                    VStack(alignment: .leading, spacing: 4) {
                        DeskHint("Previews you looked at and didn’t keep. They stay here in case you change your mind.")
                        ForEach(tried, id: \.id) { version in row(version, foldedCount: nil, groupID: nil) }
                    }.padding(.top, 4)
                } label: {
                    Text("Tried, not kept  \(tried.count)").font(.callout.weight(.medium))
                }.padding(.top, 6)
            }
        }
    }

    private func row(_ version: GradeRecord, foldedCount: Int?, groupID: UUID?, removes: [GradeRecord]? = nil) -> some View {
        let removable = (removes ?? [version]).filter(studio.canRemoveVersion).map(\.id)
        let current = version.id == studio.clip?.workingGradeID
        let approved = version.id == studio.clip?.acceptedGradeID
        let previewing = studio.activeCandidate == version.id && studio.liveMatchGradeID != version.id
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                thumbnail(version.id)
                VStack(alignment: .leading, spacing: 3) {
                    Text(foldedCount.map { _ in "Adjustments" } ?? version.label).fontWeight(.medium).lineLimit(1)
                    HStack(spacing: 6) {
                        if let date = version.savedAt {
                            Text(date, format: .relative(presentation: .named)).monospacedDigit()
                        }
                        if let foldedCount { Text("· \(foldedCount) steps") }
                    }.font(.caption).foregroundStyle(Desk.muted)
                    HStack(spacing: 8) {
                        if current { Label("Current", systemImage: "circle.fill") }
                        if approved { Label("Approved", systemImage: "checkmark.seal") }
                        if previewing { Label("Previewing", systemImage: "eye") }
                    }.font(.caption).foregroundStyle(Desk.accent)
                }
                Spacer(minLength: 0)
                if let groupID {
                    Button {
                        if expanded.contains(groupID) { expanded.remove(groupID) } else { expanded.insert(groupID) }
                    } label: {
                        Image(systemName: expanded.contains(groupID) ? "chevron.down" : "chevron.right")
                    }.buttonStyle(.plain).foregroundStyle(Desk.muted)
                        .accessibilityLabel(expanded.contains(groupID) ? "Hide the steps" : "Show the steps")
                }
            }
            if previewing && !current {
                HStack {
                    Button("Use This Version") { studio.applyVersion(version.id) }
                        .buttonStyle(DeskButton(primary: true))
                        .help("Make this version current. Approving stays a separate step.")
                    Button("Back") { studio.cancelDraft() }.buttonStyle(DeskButton())
                }
            }
        }
        .padding(8)
        .background(previewing ? Desk.raised : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            if current { studio.cancelDraft() } else {
                studio.viewerMode = .result
                studio.previewVersion(version.id)
            }
        }
        .contextMenu {
            Button("Preview") { studio.viewerMode = .result; studio.previewVersion(version.id) }.disabled(current)
            Button("Use This Version") { studio.applyVersion(version.id) }.disabled(current)
            Divider()
            Button(removable.count > 1 ? "Delete \(removable.count) Steps" : "Delete Version", role: .destructive) {
                studio.removeVersions(removable)
            }.disabled(removable.isEmpty || studio.isBusy)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(current ? "The current version" : "Preview this version")
        .help(current ? "The current version" : "Click to preview this version")
    }

    private func thumbnail(_ id: UUID) -> some View {
        Group {
            if let image = studio.versionThumbnail(id) {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                Desk.raised
            }
        }
        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
    }
}
