import Darwin
import Dispatch
import Foundation

final class BundledAnalysisHost {
    private let connection = NSXPCConnection(serviceName: AnalysisHostWire.identifier)

    init() {
        connection.remoteObjectInterface = NSXPCInterface(with: AnalysisHostProtocol.self)
        connection.resume()
    }

    deinit { connection.invalidate() }

    func launch(jobID: UUID, attemptID: UUID, manifest: Data, inputs: [WorkerInput], at attempt: URL) throws -> (RPCTransport, Int32) {
        let job = jobID.uuidString.lowercased()
        let id = attemptID.uuidString.lowercased()
        let prepared = try request(timeout: 5) { proxy, complete in
            proxy.prepare(job: job, attempt: id, manifest: manifest) { complete($0) }
        }
        try AnalysisHostStatus.check(prepared)
        for item in inputs {
            try Task.checkCancellation()
            let source = attempt.appending(path: "inputs").appending(path: item.filename)
            try item.bytes.write(to: source, options: .withoutOverwriting)
            let fd = Darwin.open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw WorkerError.protocolFailure }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            let staged = try request(timeout: 30) { proxy, complete in
                proxy.stage(filename: item.filename, input: handle) { complete($0) }
            }
            try AnalysisHostStatus.check(staged)
            try FileManager.default.removeItem(at: source)
        }
        let (writer, reader, hostPID, workerPID, status) = try request(timeout: 5) { proxy, complete in
            proxy.launch { complete(($0, $1, $2, $3, $4)) }
        }
        try AnalysisHostStatus.check(status)
        guard let writer, let reader, hostPID > 0, workerPID > 0, hostPID != getpid(),
              workerPID != hostPID, workerPID != getpid() else {
            throw WorkerError.protocolFailure
        }
        return (try RPCTransport(writer: writer, reader: reader), workerPID)
    }

    func complete(timeout: TimeInterval = 5, checkTask: Bool = true) throws {
        let status = try request(timeout: timeout, checkTask: checkTask) { proxy, complete in
            proxy.complete { complete($0) }
        }
        try AnalysisHostStatus.check(status)
    }

    func collectTrackingOutputs(at attempt: URL, inputBytes: Int) throws {
        let (list, status) = try request(timeout: 5) { proxy, complete in
            proxy.finishTracking { complete(($0, $1)) }
        }
        try AnalysisHostStatus.check(status)
        guard let list, list.count <= AnalysisHostWire.trackingOutputLimit * 73 + 2,
              let names = try? JSONDecoder().decode([String].self, from: list),
              (1...AnalysisHostWire.trackingOutputLimit).contains(names.count), Set(names).count == names.count,
              names.contains("manifest.json"), names.allSatisfy(AnalysisHostWire.trackingOutputName) else {
            throw WorkerError.protocolFailure
        }
        let tracking = attempt.appending(path: "outputs/mask-track")
        try FileManager.default.createDirectory(at: tracking, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        var remainingBytes = AnalysisHostWire.stagingLimit - inputBytes
        for name in names {
            let (handle, code) = try request(timeout: 5) { proxy, complete in
                proxy.openTrackingOutput(filename: name) { complete(($0, $1)) }
            }
            try AnalysisHostStatus.check(code)
            guard let handle else { throw WorkerError.protocolFailure }
            let size = try AnalysisHostWire.size(of: handle)
            guard size <= remainingBytes else { throw WorkerError.resourceLimit }
            try AnalysisHostWire.copy(handle, to: tracking.appending(path: name), bytes: size, checkCancellation: true)
            remainingBytes -= size
        }
    }

    private func request<Value: Sendable>(timeout: TimeInterval, checkTask: Bool = true,
        _ send: (AnalysisHostProtocol, @escaping @Sendable (Value) -> Void) -> Void
    ) throws -> Value {
        if checkTask { try Task.checkCancellation() }
        let reply = AnalysisHostReply<Value>()
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
            reply.complete(.failure(WorkerError.unavailable))
        }) as? AnalysisHostProtocol else {
            throw WorkerError.unavailable
        }
        send(proxy) { reply.complete(.success($0)) }
        return try reply.get(timeout: timeout, checkTask: checkTask)
    }
}

// NSXPC delivers replies on its own queues while the synchronous client waits. A
// timed-out or cancelled caller releases the connection and discards any late reply.
private final class AnalysisHostReply<Value: Sendable>: @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value: Result<Value, Error>?

    func complete(_ result: Result<Value, Error>) {
        lock.withLock {
            guard value == nil else { return }
            value = result
            ready.signal()
        }
    }

    func get(timeout: TimeInterval, checkTask: Bool) throws -> Value {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            if checkTask { try Task.checkCancellation() }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw WorkerError.timeout }
            if ready.wait(timeout: .now() + min(remaining, 0.1)) == .success {
                return try lock.withLock {
                    guard let value else { throw WorkerError.protocolFailure }
                    return try value.get()
                }
            }
        }
    }
}
