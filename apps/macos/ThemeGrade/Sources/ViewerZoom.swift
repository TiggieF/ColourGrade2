import AppKit
import SwiftUI

/// Zoom for the photo viewer, from Fit to 800% (N12). A zoom of 1 shows one photo pixel per screen pixel;
/// nil means Fit, whatever scale fitting the viewer takes.
enum ViewerZoom {
    static let steps: [Double] = [0.25, 0.5, 1, 2, 4, 8]
    static let maximum = 8.0

    /// The next step in or out from the current zoom. `fit` is the scale at which the photo fits the viewer.
    static func step(from current: Double?, fit: Double, zoomIn: Bool) -> Double? {
        let now = current ?? fit
        if zoomIn {
            return steps.first { $0 > now + 1e-9 && $0 > fit + 1e-9 } ?? current
        }
        guard current != nil, let lower = steps.last(where: { $0 < now - 1e-9 }), lower > fit + 1e-9 else { return nil }
        return lower
    }

    /// A pinch scale kept between Fit and 800%.
    static func pinch(_ scale: Double, fit: Double) -> Double? {
        scale <= fit + 1e-9 ? nil : min(maximum, scale)
    }

    /// The scale at which a photo of this many pixels fits the viewer.
    static func fitScale(width: Int, height: Int, in size: CGSize, displayScale: CGFloat) -> Double {
        guard width > 0, height > 0, size.width > 0, size.height > 0, displayScale > 0 else { return 1 }
        return min(size.width / (CGFloat(width) / displayScale), size.height / (CGFloat(height) / displayScale))
    }

    static func label(_ zoom: Double?) -> String {
        zoom.map { "\(Int(($0 * 100).rounded()))%" } ?? "Fit"
    }
}

extension WorkspaceUI {
    /// Zooms the photo one step in or out. Zooming past Fit shows the photo's own pixels.
    func zoom(in zoomIn: Bool, studio: Studio) {
        setZoom(ViewerZoom.step(from: studio.fullResolution ? zoom : nil, fit: fitScale, zoomIn: zoomIn), studio: studio)
    }

    func setZoom(_ next: Double?, studio: Studio) {
        guard studio.asset?.mediaKind == .still else { return }
        if let next {
            zoom = next
            if !studio.fullResolution {
                sideBySide = false
                studio.showPixels(true)
            }
        } else if studio.fullResolution {
            studio.showPixels(false)
        }
    }
}

/// Holding the backslash key shows the original while it is held (N12).
enum HoldToCompare {
    static func handles(characters: String?, modifiers: NSEvent.ModifierFlags, editingText: Bool) -> Bool {
        characters == "\\" && modifiers.intersection([.command, .option, .control, .shift]).isEmpty && !editingText
    }

    /// ⌘= zooms in as well as ⌘+, as in other Mac apps.
    static func isZoomIn(characters: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        characters == "=" && modifiers.intersection([.command, .option, .control]) == .command
    }
}

/// Watches the keyboard for the hold-to-compare key and ⌘=.
@MainActor
final class ViewerKeys {
    private var monitor: Any?

    func start(ui: WorkspaceUI, studio: Studio) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak ui, weak studio] event in
            let keyUp = event.type == .keyUp
            let characters = event.charactersIgnoringModifiers
            let modifiers = event.modifierFlags
            let isRepeat = !keyUp && event.isARepeat
            // Decide on the main actor with plain values; the event itself stays on this side.
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let ui, let studio else { return false }
                if keyUp {
                    guard characters == "\\", ui.holdingOriginal else { return false }
                    ui.holdingOriginal = false
                    return true
                }
                let editing = NSApp.keyWindow?.firstResponder is NSText
                // G steps back to the Overview and in again (N24).
                if !editing, !isRepeat, characters == "g", modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
                   studio.project != nil, !studio.clips.isEmpty {
                    ui.showsOverview.toggle()
                    return true
                }
                if ui.showsOverview, !editing, characters == "\\" {
                    if !isRepeat { ui.holdingOriginal = true }
                    return true
                }
                guard studio.asset?.mediaKind == .still, !editing else { return false }
                if HoldToCompare.isZoomIn(characters: characters, modifiers: modifiers) {
                    ui.zoom(in: true, studio: studio)
                    return true
                }
                guard HoldToCompare.handles(characters: characters, modifiers: modifiers, editingText: editing) else { return false }
                if !isRepeat { ui.holdingOriginal = true }
                return true
            }
            return handled ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
