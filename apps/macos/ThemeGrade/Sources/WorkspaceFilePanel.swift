import AppKit

extension NSSavePanel {
    /// File choices share the active app window's sheet lifecycle.
    @MainActor
    func chooseWorkspaceURL(_ completion: @escaping @MainActor (URL) -> Void) {
        chooseWorkspaceSelection { url in
            if let url { completion(url) }
        }
    }

    @MainActor
    func chooseWorkspaceSelection(_ completion: @escaping @MainActor (URL?) -> Void) {
        guard let parent = NSApp.keyWindow ?? NSApp.mainWindow, !(parent is NSSavePanel) else {
            completion(nil)
            return
        }
        beginSheetModal(for: parent) { [weak self] response in
            completion(response == .OK ? self?.url : nil)
        }
    }
}

extension NSOpenPanel {
    /// Several files chosen in one sheet, in the order the panel returns them.
    @MainActor
    func chooseWorkspaceURLs(_ completion: @escaping @MainActor ([URL]) -> Void) {
        guard let parent = NSApp.keyWindow ?? NSApp.mainWindow else {
            completion([])
            return
        }
        beginSheetModal(for: parent) { [weak self] response in
            completion(response == .OK ? (self?.urls ?? []) : [])
        }
    }
}
