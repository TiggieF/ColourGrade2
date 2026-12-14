import Foundation
@testable import ThemeGrade

extension VideoStudio {
    /// Waits until opening, every queued preview and any follow-up preview have finished.
    ///
    /// Awaiting one `frameTask` is not enough: when another seek lands while it runs, its cleanup
    /// starts a second preview task. Under heavy parallel test load that second task was often
    /// still running, so `readyForMaskDrawing` was checked too early.
    func settle(timeout: Duration = .seconds(60)) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if let operation { await operation.value }
            if let frameTask { await frameTask.value }
            if operation == nil, frameTask == nil, !preparingPreview { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}
