import Darwin
import Dispatch
import Foundation
import Security
import ThemeGradeContracts
import ThemeGradePlanning

final class AnalysisHostListener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard allowedConfiguration else { return false }
        let attempt = AnalysisHostAttempt()
        connection.exportedInterface = NSXPCInterface(with: AnalysisHostProtocol.self)
        connection.exportedObject = attempt
        connection.interruptionHandler = { attempt.close() }
        connection.invalidationHandler = { attempt.close() }
        connection.resume()
        return true
    }

    private var allowedConfiguration: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        func enabled(_ entitlement: String) -> Bool {
            SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) as? Bool == true
        }
        return enabled("com.apple.security.app-sandbox") && !enabled("com.apple.security.network.client")
            && !enabled("com.apple.security.network.server")
    }
}

// NSXPC can invalidate a connection while a method is running. The lock protects both the
// process and its staging directory. Every connection can reserve one attempt, then must close.
final class AnalysisHostAttempt: NSObject, AnalysisHostProtocol, @unchecked Sendable {
    private static let slot = DispatchSemaphore(value: 1)
    private let lock = NSLock()
    private var reserved = false
    private var closed = false
    private var root: URL?
    private var attemptURL: URL?
    private var expectedInputs: [String: Int] = [:]
    private var remainingBytes = AnalysisHostWire.stagingLimit
    private var process: WorkerProcess?
    private var finishedTracking = false
    private var outputDirectory: FileHandle?
    private var outputNames = Set<String>()

    func prepare(job: String, attempt: String, manifest: Data, reply: @escaping (Int) -> Void) {
        reply(update {
            guard !closed, !reserved, isUUIDv7(job), isUUIDv7(attempt) else {
                throw WorkerError.protocolFailure
            }
            guard Self.slot.wait(timeout: .now()) == .success else { throw WorkerError.busy }
            reserved = true
            guard (1...AnalysisHostWire.manifestLimit).contains(manifest.count) else {
                throw WorkerError.resourceLimit
            }
            let capability = try CanonicalJSON.decode(JSONValue.self, from: manifest)
            guard case let .object(fields) = capability, Set(fields.keys) == ["schema_version", "readable_artifacts", "writable_subtree"],
                  capability["schema_version"] == .string("1.0.0"), capability["writable_subtree"] == .string("outputs"),
                  let refs = capability["readable_artifacts"]?.arrayValue, refs.count <= AnalysisHostWire.inputLimit else {
                throw WorkerError.protocolFailure
            }
            for ref in refs {
                guard let path = ref["relative_path"]?.stringValue, path.hasPrefix("inputs/"),
                      let length = ref["byte_length"]?.stringValue, let size = Int(length), String(size) == length,
                      (1...AnalysisHostWire.derivativeLimit).contains(size), size <= remainingBytes else {
                    throw WorkerError.resourceLimit
                }
                let name = String(path.dropFirst(7))
                guard AnalysisHostWire.inputName(name), expectedInputs[name] == nil else { throw WorkerError.protocolFailure }
                expectedInputs[name] = size
                remainingBytes -= size
            }
            let directory = FileManager.default.temporaryDirectory.appending(path: "themegrade-analysis-" + UUID().uuidString)
            let location = directory.appending(path: job).appending(path: attempt)
            let fm = FileManager.default
            try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            root = directory
            for subtree in ["inputs", "outputs"] {
                try fm.createDirectory(at: location.appending(path: subtree), withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
            }
            try manifest.write(to: location.appending(path: "capability.json"), options: .withoutOverwriting)
            attemptURL = location
        })
    }

    func stage(filename: String, input: FileHandle, reply: @escaping (Int) -> Void) {
        reply(update {
            defer { try? input.close() }
            guard let attemptURL, let length = expectedInputs[filename], process == nil else {
                throw WorkerError.protocolFailure
            }
            let target = attemptURL.appending(path: "inputs").appending(path: filename)
            try AnalysisHostWire.copy(input, to: target, bytes: length, checkCancellation: false)
            expectedInputs.removeValue(forKey: filename)
        })
    }

    func launch(reply: @escaping (FileHandle?, FileHandle?, Int32, Int32, Int) -> Void) {
        lock.withLock {
            do {
                guard !closed, let root, let attemptURL, let resources = Bundle.main.resourceURL,
                      expectedInputs.isEmpty, process == nil, !finishedTracking else {
                    throw WorkerError.protocolFailure
                }
                let worker = try WorkerProcess(resources: resources, root: root, attempt: attemptURL)
                process = worker
                reply(worker.writer, worker.reader, getpid(), worker.pid, AnalysisHostStatus.ok.rawValue)
            } catch {
                reply(nil, nil, 0, 0, AnalysisHostStatus(error: error).rawValue)
            }
        }
    }

    func complete(reply: @escaping (Int) -> Void) {
        close()
        reply(AnalysisHostStatus.ok.rawValue)
    }

    func finishTracking(reply: @escaping (Data?, Int) -> Void) {
        lock.withLock {
            do {
                guard let process, let attemptURL, !finishedTracking else { throw WorkerError.protocolFailure }
                process.stop()
                self.process = nil
                finishedTracking = true
                let directory = try openTrackingDirectory(attemptURL)
                let names = try trackingNames(in: directory)
                outputDirectory = directory
                outputNames = Set(names)
                reply(try JSONEncoder().encode(names), AnalysisHostStatus.ok.rawValue)
            } catch {
                reply(nil, AnalysisHostStatus(error: error).rawValue)
            }
        }
    }

    func openTrackingOutput(filename: String, reply: @escaping (FileHandle?, Int) -> Void) {
        lock.withLock {
            do {
                guard let outputDirectory, outputNames.remove(filename) != nil else { throw WorkerError.protocolFailure }
                let fd = openat(outputDirectory.fileDescriptor, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                guard fd >= 0 else { throw WorkerError.protocolFailure }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                let size = try AnalysisHostWire.size(of: handle)
                guard size <= remainingBytes else { throw WorkerError.resourceLimit }
                remainingBytes -= size
                reply(handle, AnalysisHostStatus.ok.rawValue)
            } catch {
                reply(nil, AnalysisHostStatus(error: error).rawValue)
            }
        }
    }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            process?.stop()
            process = nil
            outputDirectory = nil
            if let root { try? FileManager.default.removeItem(at: root) }
            attemptURL = nil
            if reserved { Self.slot.signal() }
        }
    }

    private func update(_ body: () throws -> Void) -> Int {
        lock.withLock {
            do {
                try body()
                return AnalysisHostStatus.ok.rawValue
            } catch {
                return AnalysisHostStatus(error: error).rawValue
            }
        }
    }

    private func isUUIDv7(_ value: String) -> Bool {
        guard let id = UUID(uuidString: value), id.uuidString.lowercased() == value else { return false }
        let bytes = id.uuid
        return bytes.6 >> 4 == 7 && bytes.8 >> 6 == 2
    }

    private func openTrackingDirectory(_ attempt: URL) throws -> FileHandle {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let attemptFD = open(attempt.path, flags)
        guard attemptFD >= 0 else { throw WorkerError.protocolFailure }
        defer { Darwin.close(attemptFD) }
        let outputsFD = openat(attemptFD, "outputs", flags)
        guard outputsFD >= 0 else { throw WorkerError.protocolFailure }
        defer { Darwin.close(outputsFD) }
        let trackingFD = openat(outputsFD, "mask-track", flags)
        guard trackingFD >= 0 else { throw WorkerError.protocolFailure }
        return FileHandle(fileDescriptor: trackingFD, closeOnDealloc: true)
    }

    private func trackingNames(in directory: FileHandle) throws -> [String] {
        let fd = fcntl(directory.fileDescriptor, F_DUPFD_CLOEXEC, 0)
        guard fd >= 0 else { throw WorkerError.protocolFailure }
        guard let stream = fdopendir(fd) else {
            Darwin.close(fd)
            throw WorkerError.protocolFailure
        }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                guard errno == 0 else { throw WorkerError.protocolFailure }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(bytes: $0.prefix(length), encoding: .utf8)
            }
            if name == "." || name == ".." { continue }
            guard let name, AnalysisHostWire.trackingOutputName(name) else { throw WorkerError.protocolFailure }
            guard names.count < AnalysisHostWire.trackingOutputLimit else { throw WorkerError.resourceLimit }
            names.append(name)
        }
        guard names.contains("manifest.json") else { throw WorkerError.protocolFailure }
        return names.sorted()
    }
}

let listener = NSXPCListener.service()
let delegate = AnalysisHostListener()
listener.delegate = delegate
listener.resume()
