import Dispatch
import Foundation

// A lease is held until the owning media reader is closed. Audio shares the export's lease.
final class VideoDecodeAdmission {
    private static let available = DispatchSemaphore(value: 2)

    static func acquire(isCancelled: () -> Bool = { false }) throws -> VideoDecodeAdmission {
        while true {
            if isCancelled() { throw CancellationError() }
            try Task.checkCancellation()
            if available.wait(timeout: .now() + .milliseconds(75)) == .success {
                return VideoDecodeAdmission()
            }
        }
    }

    // An async preview must never park a cooperative thread behind a long
    // export. Keep the same two permits for synchronous exports and previews.
    static func acquireReader() async throws -> VideoDecodeAdmission {
        while true {
            try Task.checkCancellation()
            if let admission = tryAcquireImmediately() { return admission }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func tryAcquireImmediately() -> VideoDecodeAdmission? {
        available.wait(timeout: .now()) == .success ? VideoDecodeAdmission() : nil
    }

    private init() {}
    deinit { Self.available.signal() }
}
