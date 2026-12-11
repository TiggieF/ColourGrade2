import CryptoKit
import Darwin
import Dispatch
import Foundation
import ThemeGradeContracts

public enum WorkerError: Error, LocalizedError {
    case unavailable
    case busy
    case incompatibleVersion
    case protocolFailure
    case resourceLimit
    case timeout
    case rejection(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable: "The bundled analysis worker is unavailable. Manual grading is ready."
        case .busy: "Another analysis request is running. Retry when it finishes."
        case .incompatibleVersion: "The analysis worker version is incompatible. Manual grading is ready."
        case .protocolFailure: "The analysis worker returned an invalid response."
        case .resourceLimit: "The analysis inputs exceed the job staging budget."
        case .timeout: "The analysis worker did not finish before its deadline."
        case let .rejection(message): message
        }
    }
}

public struct WorkerScope: Sendable {
    public let jobID: UUID
    public let attemptID: UUID
    public let contextID: UUID
    public let projectID: UUID
    public let revision: Int64
    public let sourceAssetID: UUID
    public let sourceDigest: String
    public let clipInstanceID: UUID
    public let mappingID: UUID
    public let gradeID: UUID
    public let themeID: UUID
    public let themeVersionID: UUID
    public let sourceRange: RationalRange?

    public init(
        jobID: UUID = UUIDv7.make(), attemptID: UUID = UUIDv7.make(), contextID: UUID = UUIDv7.make(),
        projectID: UUID, revision: Int64, sourceAssetID: UUID, sourceDigest: String, clipInstanceID: UUID,
        mappingID: UUID, gradeID: UUID, themeID: UUID, themeVersionID: UUID, sourceRange: RationalRange? = nil
    ) {
        self.jobID = jobID
        self.attemptID = attemptID
        self.contextID = contextID
        self.projectID = projectID
        self.revision = revision
        self.sourceAssetID = sourceAssetID
        self.sourceDigest = sourceDigest
        self.clipInstanceID = clipInstanceID
        self.mappingID = mappingID
        self.gradeID = gradeID
        self.themeID = themeID
        self.themeVersionID = themeVersionID
        self.sourceRange = sourceRange
    }

    public var json: JSONValue {
        .object([
            "job_id": .uuid(jobID), "attempt_id": .uuid(attemptID), "context_id": .uuid(contextID),
            "project_id": .uuid(projectID), "project_revision": .string(String(revision)),
            "source_asset_id": .uuid(sourceAssetID), "source_sha256": .string(sourceDigest),
            "clip_instance_id": .uuid(clipInstanceID), "clip_mapping_version_id": .uuid(mappingID),
            "base_grade_version_id": .uuid(gradeID), "theme_id": .uuid(themeID),
            "theme_version_id": .uuid(themeVersionID), "source_range": sourceRange.flatMap { try? CanonicalJSON.value($0) } ?? .null
        ])
    }
}

public extension JSONValue {
    static func uuid(_ id: UUID) -> Self { .string(id.uuidString.lowercased()) }
}

public struct WorkerInput: Sendable {
    let filename: String
    let bytes: Data
    let mediaType: String
    let role: String

    public init(filename: String, bytes: Data, mediaType: String, role: String) {
        self.filename = filename
        self.bytes = bytes
        self.mediaType = mediaType
        self.role = role
    }

    public var reference: JSONValue {
        .object([
            "sha256": .string(ContentDigest.sha256(bytes)),
            "relative_path": .string("inputs/" + filename),
            "byte_length": .string(String(bytes.count)),
            "media_type": .string(mediaType),
            "role": .string(role)
        ])
    }

    public func image(width: Int, height: Int, profile: ColorProfile) -> JSONValue {
        .object([
            "artifact": reference, "width": .number(Double(width)), "height": .number(Double(height)),
            "profile_id": .string(profile.rawValue), "sample_encoding": .string("encoded")
        ])
    }
}

package enum WorkerAttemptEvent {
    case launched(workerPID: Int32)
    case started
    case cancellationAcknowledged(alreadyTerminal: Bool)
    case computationCancelled
}

public struct WorkerClient: Sendable {
    private static let workerSlot = DispatchSemaphore(value: 1)
    public let root: URL
    public let python: URL
    public let moduleDirectory: URL
    public let dependenciesDirectory: URL
    private let resources: URL
    private let bundledHost: URL?

    /// A direct subprocess for trusted development fixtures and tests.
    public init(root: URL, resources: URL) {
        self.init(root: root, resources: resources, bundledHost: nil)
    }

    /// The packaged application uses only its embedded AnalysisHost service.
    public init(root: URL, appBundle: Bundle) {
        let host = appBundle.bundleURL.appending(path: "Contents/XPCServices/AnalysisHost.xpc/Contents")
        self.init(root: root, resources: host.appending(path: "Resources"),
                  bundledHost: host.appending(path: "MacOS/AnalysisHost"))
    }

    private init(root: URL, resources: URL, bundledHost: URL?) {
        self.root = root
        self.resources = resources
        self.bundledHost = bundledHost
        python = resources.appendingPathComponent("Python/bin/python3.11")
        moduleDirectory = resources.appendingPathComponent("Analysis")
        dependenciesDirectory = resources.appendingPathComponent("AnalysisDependencies")
    }

    /// A packaging preflight. The worker handshake and adapter load confirm the runtime can run tracking.
    public var hasMaskTrackingRuntime: Bool {
        let files = FileManager.default
        return runtimePresent
            && files.isReadableFile(atPath: moduleDirectory.appending(path: "themegrade_worker/__main__.py").path)
            && files.isReadableFile(atPath: dependenciesDirectory.appending(path: "cv2/__init__.py").path)
            && files.isReadableFile(atPath: dependenciesDirectory
                .appending(path: "opencv_python_headless-4.10.0.84.dist-info/METADATA").path)
    }

    package func sourceImplementationDigest() throws -> String {
        let source = moduleDirectory.appending(path: "themegrade_worker").resolvingSymlinksInPath()
        guard let enumerator = FileManager.default.enumerator(atPath: source.path) else {
            throw WorkerError.unavailable
        }
        let files = enumerator.compactMap { $0 as? String }.filter { $0.hasSuffix(".py") }
            .sorted { lhs, rhs in
                lhs.split(separator: "/").lexicographicallyPrecedes(rhs.split(separator: "/")) {
                    $0.utf8.lexicographicallyPrecedes($1.utf8)
                }
            }
        guard !files.isEmpty else { throw WorkerError.unavailable }
        // Match the worker's digest of repository-relative paths and raw file digests.
        var hasher = SHA256()
        for relative in files {
            try Task.checkCancellation()
            hasher.update(data: Data("services/analysis/themegrade_worker/\(relative)\u{0}".utf8))
            hasher.update(data: Data(SHA256.hash(data: try Data(contentsOf: source.appending(path: relative)))))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private var runtimePresent: Bool {
        let files = FileManager.default
        return files.isExecutableFile(atPath: python.path)
            && (bundledHost.map { files.isExecutableFile(atPath: $0.path) } ?? true)
    }

    public func run(
        method: String, scope: WorkerScope, payload: JSONValue, inputs: [WorkerInput] = []
    ) throws -> JSONValue {
        try run(method: method, jobID: scope.jobID, attemptID: scope.attemptID, scope: scope.json,
                payload: payload, inputs: inputs) { result, _ in result }
    }

    package func run(method: String, scope: WorkerScope, payload: JSONValue,
                     observe: (WorkerAttemptEvent) throws -> Void) throws -> JSONValue {
        try run(method: method, jobID: scope.jobID, attemptID: scope.attemptID, scope: scope.json,
                payload: payload, inputs: [], observe: observe) { result, _ in result }
    }

    /// The native consumer reads approved derivative paths while this attempt still owns them.
    public func runMaskTracking<Result>(
        scope: WorkerScope, payload: JSONValue, inputs: [WorkerInput],
        consume: (JSONValue, URL) throws -> Result
    ) throws -> Result {
        try run(method: "mask.track", jobID: scope.jobID, attemptID: scope.attemptID, scope: scope.json,
                payload: payload, inputs: inputs, consume: consume)
    }

    public func runPreferenceFixture(
        jobID: UUID, attemptID: UUID, themeID: UUID, versionID: UUID, manifest: Data,
        trainingGroups: [UUID], validationGroups: [UUID]
    ) throws -> JSONValue {
        let input = WorkerInput(filename: "preference-evidence.json", bytes: manifest,
                                mediaType: "application/json", role: "manifest")
        let scope: JSONValue = .object([
            "job_id": .uuid(jobID), "attempt_id": .uuid(attemptID), "context_id": .uuid(jobID),
            "project_id": .null, "project_revision": .null, "source_asset_id": .null, "source_sha256": .null,
            "clip_instance_id": .null, "clip_mapping_version_id": .null, "base_grade_version_id": .null,
            "theme_id": .uuid(themeID), "theme_version_id": .uuid(versionID), "source_range": .null
        ])
        let payload: JSONValue = .object([
            "evidence": input.reference,
            "training_config": .object([
                "algorithm": .string("tg-pref-logistic-1"), "seed": .number(1729),
                "feature_schema": .string(PreferenceFeatures.schemaVersion)
            ]),
            "split": .object([
                "train_groups": .array(trainingGroups.map(JSONValue.uuid)),
                "validation_groups": .array(validationGroups.map(JSONValue.uuid))
            ])
        ])
        return try run(method: "preference.train", jobID: jobID, attemptID: attemptID, scope: scope,
                       payload: payload, inputs: [input]) { result, _ in result }
    }

    private func run<Result>(
        method: String, jobID: UUID, attemptID: UUID, scope: JSONValue,
        payload: JSONValue, inputs: [WorkerInput],
        observe: (WorkerAttemptEvent) throws -> Void = { _ in }, consume: (JSONValue, URL) throws -> Result
    ) throws -> Result {
        guard runtimePresent else { throw WorkerError.unavailable }
        try Task.checkCancellation()
        guard Self.workerSlot.wait(timeout: .now()) == .success else { throw WorkerError.busy }
        defer { Self.workerSlot.signal() }
        guard inputs.count <= AnalysisHostWire.inputLimit else { throw WorkerError.resourceLimit }
        var remainingBytes = AnalysisHostWire.stagingLimit
        var names = Set<String>()
        for item in inputs {
            guard AnalysisHostWire.inputName(item.filename), names.insert(item.filename).inserted else {
                throw WorkerError.protocolFailure
            }
            guard (1...AnalysisHostWire.derivativeLimit).contains(item.bytes.count), item.bytes.count <= remainingBytes else {
                throw WorkerError.resourceLimit
            }
            remainingBytes -= item.bytes.count
        }
        let attempt = root.appendingPathComponent(jobID.uuidString.lowercased())
            .appendingPathComponent(attemptID.uuidString.lowercased())
        let inputPath = attempt.appendingPathComponent("inputs")
        let fm = FileManager.default
        try fm.createDirectory(at: inputPath, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: attempt) }
        try fm.createDirectory(at: attempt.appendingPathComponent("outputs"), withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        let references = try inputs.map { input in
            try Task.checkCancellation()
            return input.reference
        }
        let capabilities: JSONValue = .object([
            "schema_version": .string("1.0.0"), "readable_artifacts": .array(references),
            "writable_subtree": .string("outputs")
        ])
        let manifest = try CanonicalJSON.encode(capabilities)
        guard manifest.count <= AnalysisHostWire.manifestLimit else { throw WorkerError.resourceLimit }

        let host: BundledAnalysisHost?
        let developmentWorker: WorkerProcess?
        var transport: RPCTransport
        let workerPID: Int32
        if bundledHost != nil {
            let service = BundledAnalysisHost()
            host = service
            developmentWorker = nil
            (transport, workerPID) = try service.launch(jobID: jobID, attemptID: attemptID, manifest: manifest,
                                                       inputs: inputs, at: attempt)
        } else {
            host = nil
            for item in inputs {
                try Task.checkCancellation()
                try item.bytes.write(to: inputPath.appendingPathComponent(item.filename), options: .withoutOverwriting)
            }
            try manifest.write(to: attempt.appending(path: "capability.json"), options: .withoutOverwriting)
            let process = try WorkerProcess(resources: resources, root: root, attempt: attempt)
            developmentWorker = process
            workerPID = process.pid
            do {
                transport = try RPCTransport(writer: process.writer, reader: process.reader)
            } catch {
                process.stop()
                throw error
            }
        }
        var hostCompleted = false
        defer {
            developmentWorker?.stop()
            if !hostCompleted { try? host?.complete(timeout: 1, checkTask: false) }
        }
        try observe(.launched(workerPID: workerPID))
        let hello = try transport.call("worker.hello", params: .object([
            "protocol_version": .string("1.0.0"), "app_build": .string("0.1.0-dev"),
            "supported_schema_versions": .array([.string("1.0.0")]),
            "operation_version": .string("tg-color-1"), "capability_limit": .number(8_388_608)
        ]), timeout: 5)
        guard hello["protocol_version"] == .string("1.0.0"),
              hello["schema_version"] == .string("1.0.0"),
              hello["supported_schema_versions"]?.arrayValue?.contains(.string("1.0.0")) == true,
              hello["operation_version"] == .string("tg-color-1") else { throw WorkerError.incompatibleVersion }
        guard hello["adapter_capabilities"]?["methods"]?.arrayValue?.contains(.string(method)) == true else {
            let message = method == "mask.track" ? "The pinned OpenCV tracking worker is unavailable."
                : "The analysis worker does not support this request."
            throw WorkerError.rejection(message)
        }
        let timeout: TimeInterval
        switch method {
        case "analysis.shots", "analysis.shot_histograms", "mask.track": timeout = 600
        case "analysis.describe", "analysis.retrieve", "preference.train": timeout = 120
        default: timeout = 60
        }
        let requestID = UUIDv7.make()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        // Only a fully submitted request can be followed by another frame on this connection.
        try transport.send(method, id: requestID, params: .object([
            "schema_version": .string("1.0.0"), "scope": scope, "payload": payload
        ]), before: deadline)
        let result: JSONValue
        do {
            result = try transport.reply(to: requestID, before: deadline) { progress in
                guard progress["job_id"] == .uuid(jobID), progress["attempt_id"] == .uuid(attemptID),
                      progress["stage"] == .string("compute"), progress["event_sequence"] == .string("1") else { return }
                try observe(.started)
            }
        } catch is CancellationError {
            // The two-second acknowledgement target is measured independently of the
            // additional eight seconds allowed for an unresponsive worker to return.
            try? transport.cancel(jobID: jobID, attemptID: attemptID, requestID: requestID,
                                  before: ProcessInfo.processInfo.systemUptime + 10, observe: observe)
            throw CancellationError()
        }
        try Task.checkCancellation()
        if method == "mask.track", let host {
            try host.collectTrackingOutputs(at: attempt, inputBytes: AnalysisHostWire.stagingLimit - remainingBytes)
        }
        try host?.complete()
        hostCompleted = true
        try Task.checkCancellation()
        return try consume(result, attempt)
    }
}

struct RPCTransport {
    let writer: FileHandle
    let reader: FileHandle
    private var pending = Data()

    init(writer: FileHandle, reader: FileHandle) throws {
        let fd = writer.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags != -1, fcntl(fd, F_SETFL, flags | O_NONBLOCK) != -1,
              fcntl(fd, F_SETNOSIGPIPE, 1) != -1 else { throw WorkerError.protocolFailure }
        self.writer = writer
        self.reader = reader
    }

    func send(_ method: String, id: UUID, params: JSONValue, before deadline: TimeInterval,
              checkTask: Bool = true) throws {
        let data = try CanonicalJSON.encode(JSONValue.object([
            "jsonrpc": .string("2.0"), "id": .uuid(id), "method": .string(method), "params": params
        ]))
        guard data.count <= 8_388_608 else { throw WorkerError.protocolFailure }
        let frame = Data("Content-Length: \(data.count)\r\n\r\n".utf8) + data
        let fd = writer.fileDescriptor
        try frame.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var sent = 0
            while sent < raw.count {
                try wait(fd: fd, events: Int16(POLLOUT), before: deadline, checkTask: checkTask)
                let written = Darwin.write(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                if written == -1, errno == EAGAIN || errno == EINTR { continue }
                guard written > 0 else { throw WorkerError.protocolFailure }
                sent += written
            }
        }
    }

    mutating func call(_ method: String, params: JSONValue, timeout: TimeInterval) throws -> JSONValue {
        let id = UUIDv7.make()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        try send(method, id: id, params: params, before: deadline)
        return try reply(to: id, before: deadline)
    }

    mutating func reply(to id: UUID, before deadline: TimeInterval,
                        progress: (JSONValue) throws -> Void = { _ in }) throws -> JSONValue {
        let response = try nextResponse(before: deadline, checkTask: true, progress: progress)
        guard response["id"] == .uuid(id) else { throw WorkerError.protocolFailure }
        if let error = response["error"] {
            throw WorkerError.rejection(error["message"]?.stringValue ?? "The analysis worker rejected the request.")
        }
        guard let result = response["result"] else { throw WorkerError.protocolFailure }
        return result
    }

    mutating func cancel(jobID: UUID, attemptID: UUID, requestID: UUID, before deadline: TimeInterval,
                         observe: (WorkerAttemptEvent) throws -> Void) throws {
        let id = UUIDv7.make()
        try send("worker.cancel", id: id, params: .object([
            "job_id": .uuid(jobID), "attempt_id": .uuid(attemptID),
            "reason": .string("user_cancelled"), "schema_version": .string("1.0.0")
        ]), before: deadline, checkTask: false)
        var acknowledged = false
        var computationEnded = false
        while !acknowledged || !computationEnded {
            let response = try nextResponse(before: deadline, checkTask: false)
            switch response["id"] {
            case .uuid(id) where !acknowledged:
                guard let result = response["result"], result["schema_version"] == .string("1.0.0"),
                      result["acknowledged"] == .bool(true), case let .bool(alreadyTerminal) = result["already_terminal"] else {
                    throw WorkerError.protocolFailure
                }
                acknowledged = true
                try observe(.cancellationAcknowledged(alreadyTerminal: alreadyTerminal))
            case .uuid(requestID) where !computationEnded:
                computationEnded = true
                if response["error"]?["data"]?["code"] == .string("E_CANCELLED") {
                    try observe(.computationCancelled)
                }
            default: throw WorkerError.protocolFailure
            }
        }
    }

    private mutating func nextResponse(before deadline: TimeInterval, checkTask: Bool,
                                        progress: (JSONValue) throws -> Void = { _ in }) throws -> JSONValue {
        while true {
            let response = try readFrame(before: deadline, checkTask: checkTask)
            guard response["jsonrpc"] == .string("2.0") else { throw WorkerError.protocolFailure }
            if response["id"] == nil {
                if response["method"] == .string("worker.progress"), let params = response["params"] {
                    try progress(params)
                    continue
                }
                if response["method"] == .string("worker.log") { continue }
                throw WorkerError.protocolFailure
            }
            guard (response["error"] == nil) != (response["result"] == nil) else {
                throw WorkerError.protocolFailure
            }
            return response
        }
    }

    private mutating func readFrame(before deadline: TimeInterval, checkTask: Bool) throws -> JSONValue {
        let separator = Data([13, 10, 13, 10])
        let headerLimit = 8192
        while pending.range(of: separator) == nil {
            guard pending.count <= headerLimit + separator.count - 1 else { throw WorkerError.protocolFailure }
            try fill(before: deadline, checkTask: checkTask)
        }
        guard let end = pending.range(of: separator), end.lowerBound - pending.startIndex <= headerLimit,
              let header = String(data: pending[..<end.lowerBound], encoding: .ascii) else {
            throw WorkerError.protocolFailure
        }
        let headers = header.components(separatedBy: "\r\n")
        let lengths = headers.filter { $0.lowercased().hasPrefix("content-length:") }
        guard lengths.count == 1, headers.count <= 2,
              headers.allSatisfy({ $0.lowercased().hasPrefix("content-length:") ||
                  $0.lowercased() == "content-type: application/json; charset=utf-8" }),
              let value = lengths[0].split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces),
              !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
              let length = Int(value), (1...8_388_608).contains(length) else {
            throw WorkerError.protocolFailure
        }
        // Keep a fragmented frame intact if cancellation interrupts the read.
        let frameLength = end.upperBound - pending.startIndex + length
        while pending.count < frameLength { try fill(before: deadline, checkTask: checkTask) }
        let body = pending[end.upperBound..<pending.startIndex + frameLength]
        pending.removeFirst(frameLength)
        do {
            return try CanonicalJSON.decode(JSONValue.self, from: Data(body))
        } catch {
            throw WorkerError.protocolFailure
        }
    }

    private mutating func fill(before deadline: TimeInterval, checkTask: Bool) throws {
        let fd = reader.fileDescriptor
        try wait(fd: fd, events: Int16(POLLIN), before: deadline, checkTask: checkTask)
        var bytes = [UInt8](repeating: 0, count: 16_384)
        let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        guard count > 0 else { throw WorkerError.protocolFailure }
        pending.append(contentsOf: bytes.prefix(count))
    }

    private func wait(fd: Int32, events: Int16, before deadline: TimeInterval, checkTask: Bool = true) throws {
        var event = pollfd(fd: fd, events: events, revents: 0)
        while true {
            if checkTask { try Task.checkCancellation() }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw WorkerError.timeout }
            let milliseconds = Int32(ceil(min(remaining, 0.1) * 1_000))
            let ready = Darwin.poll(&event, 1, milliseconds)
            if ready == 0 || (ready == -1 && errno == EINTR) { continue }
            guard ready > 0, event.revents & events != 0 else { throw WorkerError.protocolFailure }
            return
        }
    }
}
