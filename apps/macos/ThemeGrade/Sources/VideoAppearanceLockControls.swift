import SwiftUI
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence

struct VideoAppearanceLockControls: View {
    let video: VideoStudio
    let mask: VideoLocalGradeMask?

    private var locks: [AppearanceLockV1] { video.recipe?.appearanceLocks ?? [] }

    var body: some View {
        GroupBox("Appearance Locks") {
            VStack(alignment: .leading, spacing: 8) {
                if let mask {
                    Button("Pin Saved Appearance for \(mask.label)") {
                        do { try video.pinAppearance(mask) }
                        catch { video.issue = error.localizedDescription }
                    }
                    .disabled(locks.count >= 4 || video.hasDraftControls)
                } else if locks.isEmpty {
                    Text("Select a reviewed mask to pin a saved appearance.")
                        .foregroundStyle(Desk.muted)
                }
                ForEach(Array(locks.enumerated()), id: \.element.id) { index, lock in
                    HStack {
                        let name = video.studio.protectionLabels[lock.id] ?? "Lock \(index + 1)"
                        Text("\(name) · \(video.appearanceBaselineLabel(lock))")
                        Spacer()
                        Button("Unlock") {
                            do { try video.unlockAppearance(lock.id) }
                            catch { video.issue = error.localizedDescription }
                        }
                        .accessibilityLabel("Unlock appearance lock \(index + 1)")
                        .disabled(video.hasDraftControls)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(!video.selectionMatches || video.operation != nil)
    }
}

extension VideoStudio {
    func appearanceBaselineLabel(_ lock: AppearanceLockV1) -> String {
        (try? studio.coordinator?.grade(id: lock.baselineGradeVersionID).label) ?? "Saved grade"
    }

    func pinAppearance(_ selected: VideoLocalGradeMask) throws {
        guard selectionMatches, operation == nil, !hasDraftControls, let clip, let project, let state = studio.coordinator else {
            throw ContractError.invalid("Select the video occurrence and save its grade before pinning an appearance.")
        }
        let bundle = try MaskBundle.decode(state.artifact(digest: selected.manifestDigest))
        stop()
        _ = try state.pinAppearance(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
            baseGradeID: clip.workingGradeID, maskTrackID: bundle.maskTrackID, maskRevisionDigest: selected.manifestDigest,
            sourceRange: selected.sourceRange)
        try studio.refreshProject(choose: clip.id)
        synchronizeGrade()
        status = "Pinned the saved appearance in \(selected.label)"
    }

    func unlockAppearance(_ id: UUID) throws {
        guard selectionMatches, operation == nil, !hasDraftControls, let clip, let project, let state = studio.coordinator else {
            throw ContractError.invalid("Select the grade that owns this appearance lock.")
        }
        stop()
        _ = try state.unlockAppearance(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
            baseGradeID: clip.workingGradeID, lockIDs: [id])
        try studio.refreshProject(choose: clip.id)
        synchronizeGrade()
        status = "Removed the appearance lock from the working grade"
    }
}
