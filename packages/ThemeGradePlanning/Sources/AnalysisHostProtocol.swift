import Darwin
import Foundation

/// Dispatches one immutable attempt. Data carries only the staging allowlist, and the
/// file handles carry only authorized files or the two ends of the worker RPC stream.
@objc(TGAnalysisHostProtocol)
package protocol AnalysisHostProtocol {
    func prepare(job: String, attempt: String, manifest: Data, reply: @escaping (Int) -> Void)
    func stage(filename: String, input: FileHandle, reply: @escaping (Int) -> Void)
    func launch(reply: @escaping (FileHandle?, FileHandle?, Int32, Int32, Int) -> Void)
    func complete(reply: @escaping (Int) -> Void)
    func finishTracking(reply: @escaping (Data?, Int) -> Void)
    func openTrackingOutput(filename: String, reply: @escaping (FileHandle?, Int) -> Void)
}

package enum AnalysisHostWire {
    package static let identifier = "local.themegrade.AnalysisHost"
    package static let derivativeLimit = 512 * 1024 * 1024
    package static let stagingLimit = 4 * 1024 * 1024 * 1024
    package static let manifestLimit = 256 * 1024
    package static let inputLimit = 2048
    // At most two planes per supported tracking sample plus the manifest.
    package static let trackingOutputLimit = 14_401

    package static func inputName(_ name: String) -> Bool {
        (1...255).contains(name.utf8.count) && ![".", ".."].contains(name)
            && name.utf8.allSatisfy { (45...46).contains($0) || (48...57).contains($0)
                || (65...90).contains($0) || $0 == 95 || (97...122).contains($0) }
    }

    package static func trackingOutputName(_ name: String) -> Bool {
        if name == "manifest.json" { return true }
        return name.count == 70 && name.hasSuffix(".u16le")
            && name.dropLast(6).utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    package static func size(of handle: FileHandle) throws -> Int {
        let fd = handle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        var info = stat()
        guard flags != -1, flags & O_ACCMODE == O_RDONLY, fstat(fd, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              (1...Int64(derivativeLimit)).contains(info.st_size) else {
            throw WorkerError.protocolFailure
        }
        return Int(info.st_size)
    }

    package static func copy(_ input: FileHandle, to target: URL, bytes: Int, checkCancellation: Bool) throws {
        guard try size(of: input) == bytes, lseek(input.fileDescriptor, 0, SEEK_SET) == 0 else {
            throw WorkerError.protocolFailure
        }
        let targetFD = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard targetFD >= 0 else { throw WorkerError.protocolFailure }
        let output = FileHandle(fileDescriptor: targetFD, closeOnDealloc: true)
        var remaining = bytes
        while remaining > 0 {
            if checkCancellation { try Task.checkCancellation() }
            guard let data = try input.read(upToCount: min(remaining, 1_048_576)), !data.isEmpty else {
                throw WorkerError.protocolFailure
            }
            try output.write(contentsOf: data)
            remaining -= data.count
        }
        guard try size(of: input) == bytes else { throw WorkerError.protocolFailure }
        try output.close()
    }
}

package enum AnalysisHostStatus: Int {
    case ok, unavailable, busy, protocolFailure, resourceLimit

    package init(error: Error) {
        switch error {
        case WorkerError.unavailable: self = .unavailable
        case WorkerError.busy: self = .busy
        case WorkerError.resourceLimit: self = .resourceLimit
        default: self = .protocolFailure
        }
    }

    package static func check(_ code: Int) throws {
        switch Self(rawValue: code) {
        case .ok: return
        case .unavailable: throw WorkerError.unavailable
        case .busy: throw WorkerError.busy
        case .resourceLimit: throw WorkerError.resourceLimit
        default: throw WorkerError.protocolFailure
        }
    }
}
