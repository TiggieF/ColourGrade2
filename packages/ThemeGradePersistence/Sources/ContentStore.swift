import CryptoKit
import Darwin
import Foundation
import ThemeGradeContracts

struct ContentStore: Sendable {
    let root: URL
    private let directory: LibraryDirectory

    init(root: URL, create: Bool = true, directory: LibraryDirectory? = nil) throws {
        if create, directory == nil {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        self.directory = try directory ?? LibraryDirectory(root)
        self.root = root.appending(path: "objects/sha256", directoryHint: .isDirectory)
        if create {
            let objects = try openChild(parent: self.directory.descriptor, name: "objects", digest: "", create: true)
            defer { close(objects) }
            let sha256 = try openChild(parent: objects, name: "sha256", digest: "", create: true)
            close(sha256)
        }
    }

    static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func objectURL(_ digest: String) throws -> URL {
        guard Self.isDigest(digest) else { throw PersistenceError.invalid("Invalid content digest") }
        return root.appending(path: String(digest.prefix(2)), directoryHint: .isDirectory)
            .appending(path: String(digest.dropFirst(2).prefix(2)), directoryHint: .isDirectory)
            .appending(path: digest, directoryHint: .notDirectory)
    }

    private func openBucket(_ digest: String, create: Bool) throws -> Int32 {
        let objects = try openChild(parent: directory.descriptor, name: "objects", digest: digest, create: false)
        defer { close(objects) }
        let root = try openChild(parent: objects, name: "sha256", digest: digest, create: false)
        defer { close(root) }
        let first = try openChild(parent: root, name: String(digest.prefix(2)), digest: digest, create: create)
        defer { close(first) }
        return try openChild(parent: first, name: String(digest.dropFirst(2).prefix(2)), digest: digest, create: create)
    }

    private func openChild(parent: Int32, name: String, digest: String, create: Bool) throws -> Int32 {
        if create {
            if mkdirat(parent, name, 0o700) == 0 {
                guard fsync(parent) == 0 else { throw Self.fileError("Sync content directory") }
            } else if errno != EEXIST {
                throw Self.fileError("Create content directory")
            }
        }
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw PersistenceError.missing("Artifact \(digest)") }
            throw Self.fileError("Open content directory")
        }
        return fd
    }

    func containsLibraryFile(_ url: URL) throws -> Bool {
        try directory.containsParent(of: url)
    }

    struct ObjectIdentity: Equatable, Sendable {
        let device: Int64
        let inode: Int64
        let birthSeconds: Int64
        let birthNanoseconds: Int64

        init(device: Int64, inode: Int64, birthSeconds: Int64, birthNanoseconds: Int64) {
            self.device = device
            self.inode = inode
            self.birthSeconds = birthSeconds
            self.birthNanoseconds = birthNanoseconds
        }

        init(_ info: stat) {
            self.init(device: Int64(info.st_dev), inode: Int64(bitPattern: info.st_ino),
                      birthSeconds: Int64(info.st_birthtimespec.tv_sec),
                      birthNanoseconds: Int64(info.st_birthtimespec.tv_nsec))
        }
    }

    func objectIdentity(_ digest: String, length: Int64) throws -> ObjectIdentity {
        try withVerifiedObject(digest, length: length) { _, info in ObjectIdentity(info) }
    }

    func syncBucket(_ digest: String) throws {
        _ = try objectURL(digest)
        let folder = try openBucket(digest, create: false)
        defer { close(folder) }
        guard fsync(folder) == 0 else { throw Self.fileError("Sync managed source directory") }
    }

    func unlinkObject(_ digest: String, length: Int64, expected: ObjectIdentity, beforeUnlink: () throws -> Void) throws {
        try withVerifiedObject(digest, length: length) { folder, snapshot in
            guard ObjectIdentity(snapshot) == expected else { throw PersistenceError.conflict("The managed copy has changed since confirmation") }
            try beforeUnlink()
            try directory.requireCurrentPath()
            var entry = stat()
            guard fstatat(folder, digest, &entry, AT_SYMLINK_NOFOLLOW) == 0,
                  Self.isSameRegularFile(snapshot, entry) else {
                throw PersistenceError.conflict("The managed copy has changed since verification")
            }
            guard unlinkat(folder, digest, 0) == 0 else { throw Self.fileError("Remove managed source copy") }
            guard fsync(folder) == 0 else { throw Self.fileError("Sync managed source directory") }
        }
    }

    /// Removes a file that nothing uses any more, and its folders once they are empty. A file that is already gone is fine.
    func discardObject(_ digest: String) throws {
        let url = try objectURL(digest)
        guard unlink(url.path) == 0 || errno == ENOENT else { throw Self.fileError("Remove unused file") }
        let folder = url.deletingLastPathComponent()
        if rmdir(folder.path) == 0 { rmdir(folder.deletingLastPathComponent().path) }
    }

    /// Removes files that the library has no record of, and returns their size.
    func discardStrays(known: Set<String>, before date: Date) throws -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var bytes: Int64 = 0
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else { return 0 }
        for case let file as URL in files {
            let name = file.lastPathComponent, facts = try file.resourceValues(forKeys: keys)
            guard facts.isRegularFile == true, !known.contains(name), Self.isDigest(name) || name.hasPrefix(".stage-"),
                  let modified = facts.contentModificationDate, modified < date else { continue }
            if unlink(file.path) == 0 { bytes += Int64(facts.fileSize ?? 0) }
        }
        return bytes
    }

    private func withVerifiedObject<T>(_ digest: String, length: Int64,
                                       use: (Int32, stat) throws -> T) throws -> T {
        _ = try objectURL(digest)
        let folder = try openBucket(digest, create: false)
        defer { close(folder) }
        let fd = openat(folder, digest, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw PersistenceError.missing("Artifact \(digest)") }
            throw Self.fileError("Open content object")
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Self.fileError("Inspect content object") }
        try Self.verifyAndCopy(fd, length: length, digest: digest, output: nil)
        var verified = stat()
        guard fstat(fd, &verified) == 0, Self.isSameRegularFile(info, verified) else {
            throw PersistenceError.corrupt("The managed object changed while it was being verified")
        }
        return try use(folder, verified)
    }

    private static func isSameRegularFile(_ previous: stat, _ current: stat) -> Bool {
        current.st_mode & S_IFMT == S_IFREG && ObjectIdentity(previous) == ObjectIdentity(current) &&
            previous.st_size == current.st_size &&
            previous.st_mtimespec.tv_sec == current.st_mtimespec.tv_sec &&
            previous.st_mtimespec.tv_nsec == current.st_mtimespec.tv_nsec &&
            previous.st_ctimespec.tv_sec == current.st_ctimespec.tv_sec &&
            previous.st_ctimespec.tv_nsec == current.st_ctimespec.tv_nsec
    }

    private static func fileError(_ action: String) -> PersistenceError {
        errno == ENOSPC ? .diskFull : .corrupt("\(action) (errno \(errno))")
    }

    static func readRegular(_ fd: Int32, limit: Int64) throws -> Data {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw fileError("Inspect file") }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0, info.st_size <= limit else {
            throw PersistenceError.invalid("Expected a regular file within the byte budget")
        }
        var result = Data()
        result.reserveCapacity(Int(info.st_size))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in Darwin.read(fd, bytes.baseAddress, bytes.count) }
            if count == -1 && errno == EINTR { continue }
            guard count >= 0 else { throw fileError("Read file") }
            if count == 0 { break }
            guard Int64(result.count) + Int64(count) <= limit else {
                throw PersistenceError.invalid("File exceeded byte budget while reading")
            }
            result.append(contentsOf: buffer.prefix(count))
        }
        guard result.count == info.st_size else { throw PersistenceError.corrupt("File changed while reading") }
        return result
    }

    func get(_ digest: String, maxBytes: Int64 = 1_073_741_824) throws -> Data {
        _ = try objectURL(digest)
        let folder = try openBucket(digest, create: false)
        defer { close(folder) }
        let fd = openat(folder, digest, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw PersistenceError.missing("Artifact \(digest)") }
            throw Self.fileError("Open content object")
        }
        defer { close(fd) }
        let result = try Self.readRegular(fd, limit: maxBytes)
        guard ContentDigest.sha256(result) == digest else {
            throw PersistenceError.corrupt("Artifact \(digest) failed SHA-256 verification")
        }
        return result
    }

    @discardableResult
    func put(_ data: Data) throws -> String {
        let digest = ContentDigest.sha256(data)
        let folder = try openBucket(digest, create: true)
        defer { close(folder) }
        let temporaryName = ".stage-\(UUID().uuidString.lowercased())"
        let fd = openat(folder, temporaryName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.fileError("Create staged content object") }
        defer {
            close(fd)
            unlinkat(folder, temporaryName, 0)
        }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(fd, bytes.baseAddress?.advanced(by: offset), bytes.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw Self.fileError("Write staged content object") }
                offset += written
            }
        }
        guard fsync(fd) == 0 else { throw Self.fileError("Sync staged content object") }
        if linkat(folder, temporaryName, folder, digest, 0) != 0 {
            guard errno == EEXIST else { throw Self.fileError("Publish staged content object") }
            guard try get(digest, maxBytes: Int64(data.count)) == data else {
                throw PersistenceError.corrupt("Existing content does not match the digest")
            }
        }
        guard fsync(folder) == 0 else { throw Self.fileError("Sync published content object") }
        return digest
    }

    /// On the same disk the copy shares its space with the original, and takes no time. `checked` reads it back.
    func copyObject(_ digest: String, length: Int64, to destination: ContentStore, checked: Bool = true) throws {
        _ = try objectURL(digest)
        let folder = try openBucket(digest, create: false)
        defer { close(folder) }
        let fd = openat(folder, digest, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw PersistenceError.missing("Artifact \(digest)") }
            throw Self.fileError("Open content object")
        }
        defer { close(fd) }
        if try destination.clone(fd, digest: digest) {
            if checked { try destination.verifyObject(digest, length: length) }
        } else {
            try destination.putDescriptor(fd, digest: digest, length: length)
        }
    }

    /// False when the disk can't share space between files, or the file is already there.
    private func clone(_ input: Int32, digest: String) throws -> Bool {
        let folder = try openBucket(digest, create: true)
        defer { close(folder) }
        return fclonefileat(input, folder, digest, 0) == 0
    }

    func verifyObject(_ digest: String, length: Int64) throws {
        _ = try objectURL(digest)
        let folder = try openBucket(digest, create: false)
        defer { close(folder) }
        let fd = openat(folder, digest, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw PersistenceError.missing("Artifact \(digest)") }
            throw Self.fileError("Open content object")
        }
        defer { close(fd) }
        try Self.verifyAndCopy(fd, length: length, digest: digest, output: nil)
    }

    func copyExternalFile(_ url: URL, digest: String, length: Int64) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Self.fileError("Open original for copy") }
        defer { close(fd) }
        try putDescriptor(fd, digest: digest, length: length)
    }

    private func putDescriptor(_ input: Int32, digest: String, length: Int64) throws {
        _ = try objectURL(digest)
        guard length >= 0 else { throw PersistenceError.invalid("Invalid artifact length") }
        let folder = try openBucket(digest, create: true)
        defer { close(folder) }
        let temporary = ".stage-\(UUID().uuidString.lowercased())"
        let fd = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.fileError("Stage copied object") }
        defer {
            close(fd)
            unlinkat(folder, temporary, 0)
        }
        try Self.verifyAndCopy(input, length: length, digest: digest, output: fd)
        guard fsync(fd) == 0 else { throw Self.fileError("Sync copied object") }
        if linkat(folder, temporary, folder, digest, 0) != 0 {
            guard errno == EEXIST else { throw Self.fileError("Publish copied object") }
            let existing = openat(folder, digest, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard existing >= 0 else { throw Self.fileError("Verify existing copy") }
            defer { close(existing) }
            try Self.verifyAndCopy(existing, length: length, digest: digest, output: nil)
        }
        guard fsync(folder) == 0 else { throw Self.fileError("Sync copied content directory") }
    }

    private static func verifyAndCopy(_ input: Int32, length: Int64, digest: String, output: Int32?) throws {
        var info = stat()
        guard fstat(input, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size == length else {
            throw PersistenceError.corrupt("Copied object has the wrong type or byte length")
        }
        var count: Int64 = 0
        var buffer = Data(count: 1_048_576)
        var hash = SHA256()
        while true {
            let received = buffer.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            if received < 0, errno == EINTR { continue }
            guard received >= 0 else { throw fileError("Read copied object") }
            if received == 0 { break }
            guard Int64(received) <= length - count else {
                throw PersistenceError.corrupt("Object length changed during copy")
            }
            hash.update(data: buffer.prefix(received))
            if let output {
                try buffer.withUnsafeBytes { bytes in
                    var offset = 0
                    while offset < received {
                        let sent = Darwin.write(output, bytes.baseAddress?.advanced(by: offset), received - offset)
                        if sent < 0, errno == EINTR { continue }
                        guard sent > 0 else { throw fileError("Write copied object") }
                        offset += sent
                    }
                }
            }
            count += Int64(received)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard count == length, actual == digest else { throw PersistenceError.corrupt("Copied artifact SHA-256 mismatch") }
    }

    static func openAuthorizedDirectory(_ root: URL) throws -> Int32 {
        let directory = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw fileError("Open authorized file directory") }
        return directory
    }

    static func readAuthorizedJobFile(root: URL, relativePath: String, limit: Int64) throws -> Data {
        let directory = try openAuthorizedDirectory(root)
        defer { close(directory) }
        return try readAuthorizedFile(directory: directory, relativePath: relativePath, limit: limit)
    }

    static func readAuthorizedFile(directory: Int32, relativePath: String, limit: Int64) throws -> Data {
        try withAuthorizedFile(directory: directory, relativePath: relativePath) { fd in
            try readRegular(fd, limit: limit)
        }
    }

    func copyAuthorizedFile(directory: Int32, relativePath: String, digest: String, length: Int64) throws {
        try Self.withAuthorizedFile(directory: directory, relativePath: relativePath) { fd in
            try putDescriptor(fd, digest: digest, length: length)
        }
    }

    private static func withAuthorizedFile<T>(directory: Int32, relativePath: String,
                                               _ use: (Int32) throws -> T) throws -> T {
        let pieces = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !pieces.isEmpty, !relativePath.contains("\u{0}"), !relativePath.contains("\\"),
              !relativePath.contains(":"), pieces.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw PersistenceError.invalid("Invalid authorized relative file path")
        }
        var descriptors: [Int32] = []
        defer { descriptors.reversed().forEach { _ = close($0) } }
        for (index, piece) in pieces.enumerated() {
            let flags = index == pieces.count - 1 ? O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
                : O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            let fd = openat(descriptors.last ?? directory, piece, flags)
            guard fd >= 0 else { throw fileError("Open authorized artifact") }
            descriptors.append(fd)
        }
        guard let file = descriptors.last else { throw PersistenceError.invalid("Missing authorized file path") }
        return try use(file)
    }
}
