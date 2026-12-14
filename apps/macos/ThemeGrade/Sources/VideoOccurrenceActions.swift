import ThemeGradePersistence

extension VideoStudio {
    func duplicateOccurrence() {
        guard let clip, let project, let state = studio.coordinator else { return }
        do {
            let receipt = try state.addVideoOccurrence(projectID: project.id, expectedRevision: project.revision, from: clip.id)
            try studio.refreshProject(choose: receipt.clipID)
            reopenSelected()
            status = "Added the clip again. Its grade starts from the original."
        } catch { issue = error.localizedDescription }
    }
}
