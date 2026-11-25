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

    private init() {}
    deinit { Self.available.signal() }
}
