import ThemeGradePersistence

extension VideoStudio {
    func duplicateOccurrence() {
        guard let clip, let project, let state = studio.coordinator else { return }
        do {
            let receipt = try state.addVideoOccurrence(projectID: project.id, expectedRevision: project.revision, from: clip.id)
            try studio.refreshProject(choose: receipt.clipID)
            reopenSelected()
            status = "Added a second occurrence of the same source."
        } catch { issue = error.localizedDescription }
    }
}
