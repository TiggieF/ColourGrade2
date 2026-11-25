import Darwin
import Foundation
import ThemeGradeContracts

public enum WorkerError: Error, LocalizedError {
    case unavailable
    case protocolFailure
    case timeout
    case rejection(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable: "The bundled analysis worker is unavailable. Manual grading is ready."
        case .protocolFailure: "The analysis worker returned an invalid response."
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

public struct WorkerClient: Sendable {
    public let root: URL
    public let python: URL
    public let moduleDirectory: URL
    public let dependenciesDirectory: URL

    public init(root: URL, resources: URL) {
        self.root = root
        python = resources.appendingPathComponent("Python/bin/python3.11")
        moduleDirectory = resources.appendingPathComponent("Analysis")
        dependenciesDirectory = resources.appendingPathComponent("AnalysisDependencies")
    }

    public func run(
        method: String, scope: WorkerScope, payload: JSONValue, inputs: [WorkerInput] = []
    ) throws -> JSONValue {
        guard FileManager.default.isExecutableFile(atPath: python.path) else { throw WorkerError.unavailable }
        try Task.checkCancellation()
        let attempt = root.appendingPathComponent(scope.jobID.uuidString.lowercased())
            .appendingPathComponent(scope.attemptID.uuidString.lowercased())
        let inputPath = attempt.appendingPathComponent("inputs")
        let fm = FileManager.default
        try fm.createDirectory(at: inputPath, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: attempt) }
        try fm.createDirectory(at: attempt.appendingPathComponent("outputs"), withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        for item in inputs {
            guard !item.filename.isEmpty, ![".", ".."].contains(item.filename),
                  item.filename.utf8.allSatisfy({ (45...46).contains($0) || (48...57).contains($0)
                      || (65...90).contains($0) || $0 == 95 || (97...122).contains($0) }),
                  item.bytes.count <= 512 * 1024 * 1024 else { throw WorkerError.protocolFailure }
            try item.bytes.write(to: inputPath.appendingPathComponent(item.filename), options: .withoutOverwriting)
        }
        let capabilities: JSONValue = .object([
            "schema_version": .string("1.0.0"), "readable_artifacts": .array(inputs.map(\.reference)),
            "writable_subtree": .string("outputs")
        ])
        try CanonicalJSON.encode(capabilities).write(
            to: attempt.appendingPathComponent("capability.json"), options: .withoutOverwriting
        )

        let worker = Process()
        let requests = Pipe()
        let responses = Pipe()
        worker.executableURL = python
        worker.arguments = ["-s", "-B", "-m", "themegrade_worker", "--staging-root", root.path]
        worker.environment = [
            "PYTHONPATH": moduleDirectory.path + ":" + dependenciesDirectory.path,
            "PYTHONNOUSERSITE": "1", "OPENBLAS_NUM_THREADS": "1", "LC_ALL": "C"
        ]
        worker.currentDirectoryURL = attempt
        worker.standardInput = requests
        worker.standardOutput = responses
        worker.standardError = FileHandle.nullDevice
        try worker.run()
        let writer = requests.fileHandleForWriting
        let reader = responses.fileHandleForReading
        defer {
            try? writer.close()
            if worker.isRunning { worker.terminate() }
            try? reader.close()
        }
        var transport = RPCTransport(writer: writer, reader: reader)
        _ = try transport.call("worker.hello", params: .object([
            "protocol_version": .string("1.0.0"), "app_build": .string("0.1.0-dev"),
            "supported_schema_versions": .array([.string("1.0.0")]),
            "operation_version": .string("tg-color-1"), "capability_limit": .number(8_388_608)
        ]), timeout: 5)
        do {
            return try transport.call(method, params: .object([
                "schema_version": .string("1.0.0"), "scope": scope.json, "payload": payload
            ]), timeout: 60)
        } catch is CancellationError {
            try? transport.send("worker.cancel", id: UUIDv7.make(), params: .object([
                "job_id": .uuid(scope.jobID), "attempt_id": .uuid(scope.attemptID),
                "reason": .string("user_cancelled"), "schema_version": .string("1.0.0")
            ]))
            throw CancellationError()
        }
    }
}

private struct RPCTransport {
    let writer: FileHandle
    let reader: FileHandle
    private var pending = Data()

    init(writer: FileHandle, reader: FileHandle) {
        self.writer = writer
        self.reader = reader
    }

    func send(_ method: String, id: UUID, params: JSONValue) throws {
        let data = try CanonicalJSON.encode(JSONValue.object([
            "jsonrpc": .string("2.0"), "id": .uuid(id), "method": .string(method), "params": params
        ]))
        guard data.count <= 8_388_608 else { throw WorkerError.protocolFailure }
        try writer.write(contentsOf: Data("Content-Length: \(data.count)\r\n\r\n".utf8) + data)
    }

    mutating func call(_ method: String, params: JSONValue, timeout: TimeInterval) throws -> JSONValue {
        let id = UUIDv7.make()
        try send(method, id: id, params: params)
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            let response = try readFrame(before: deadline)
            guard response["jsonrpc"] == .string("2.0") else { throw WorkerError.protocolFailure }
            if let notification = response["method"]?.stringValue,
               ["worker.progress", "worker.log"].contains(notification), response["id"] == nil { continue }
            guard response["id"] == .uuid(id) else { throw WorkerError.protocolFailure }
            if let error = response["error"] {
                throw WorkerError.rejection(error["message"]?.stringValue ?? "The analysis worker rejected the request.")
            }
            guard let result = response["result"] else { throw WorkerError.protocolFailure }
            return result
        }
    }

    private mutating func readFrame(before deadline: TimeInterval) throws -> JSONValue {
        let separator = Data([13, 10, 13, 10])
        while pending.range(of: separator) == nil {
            guard pending.count <= 8192 else { throw WorkerError.protocolFailure }
            try fill(before: deadline)
        }
        guard let end = pending.range(of: separator), end.lowerBound - pending.startIndex <= 8192,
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
        pending.removeSubrange(..<end.upperBound)
        while pending.count < length { try fill(before: deadline) }
        let body = pending.prefix(length)
        pending.removeFirst(length)
        return try CanonicalJSON.decode(JSONValue.self, from: Data(body))
    }

    private mutating func fill(before deadline: TimeInterval) throws {
        let fd = reader.fileDescriptor
        var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while true {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw WorkerError.timeout }
            let ready = Darwin.poll(&event, 1, 100)
            if ready == 0 || (ready == -1 && errno == EINTR) { continue }
            guard ready > 0 else { throw WorkerError.protocolFailure }
            var bytes = [UInt8](repeating: 0, count: 16_384)
            let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            guard count > 0 else { throw WorkerError.protocolFailure }
            pending.append(contentsOf: bytes.prefix(count))
            return
        }
    }
}
