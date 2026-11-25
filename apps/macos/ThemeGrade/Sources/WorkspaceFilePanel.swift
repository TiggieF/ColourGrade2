import AppKit

extension NSSavePanel {
    /// File choices share the active app window's sheet lifecycle.
    @MainActor
    func chooseWorkspaceURL(_ completion: @escaping @MainActor (URL) -> Void) {
        guard let parent = NSApp.keyWindow ?? NSApp.mainWindow, !(parent is NSSavePanel) else { return }
        beginSheetModal(for: parent) { [weak self] response in
            guard response == .OK, let url = self?.url else { return }
            completion(url)
        }
    }
}
