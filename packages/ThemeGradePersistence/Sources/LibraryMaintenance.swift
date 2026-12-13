import Darwin
import Foundation

/// An open directory pins the inode used by content operations, even if its original path is moved.
final class LibraryDirectory: @unchecked Sendable {
    let url: URL
    let descriptor: Int32

    init(_ url: URL) throws {
        self.url = url
        descriptor = try ContentStore.openAuthorizedDirectory(url)
    }

    deinit {
        close(descriptor)
    }

    func requireCurrentPath() throws {
        var pinned = stat()
        var current = stat()
        guard fstat(descriptor, &pinned) == 0, lstat(url.path, &current) == 0,
              current.st_mode & S_IFMT == S_IFDIR,
              pinned.st_dev == current.st_dev, pinned.st_ino == current.st_ino else {
            throw PersistenceError.conflict("The library directory moved or was replaced. Reopen the library before continuing")
        }
    }

    func containsParent(of file: URL) throws -> Bool {
        var pinned = stat()
        guard fstat(descriptor, &pinned) == 0 else {
            throw PersistenceError.corrupt("Cannot identify the library directory")
        }
        var parent = file.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent()
        while true {
            var facts = stat()
            guard fstatat(AT_FDCWD, parent.path, &facts, 0) == 0 else {
                throw PersistenceError.conflict("Cannot verify the replacement file's directory")
            }
            if facts.st_dev == pinned.st_dev, facts.st_ino == pinned.st_ino { return true }
            let previous = parent.path
            parent.deleteLastPathComponent()
            if parent.path == previous || previous == "/" { return false }
        }
    }

}

/// Serializes registry writers and physical object snapshots across coordinators that open the same library.
final class LibraryMaintenance {
    let directory: LibraryDirectory
    private let lock = NSRecursiveLock()
    private var depth = 0
    private var ownedAttempts: [UUID: JobLaneLease] = [:]

    init(root: URL) throws {
        directory = try LibraryDirectory(root)
    }

    /// All lease acquisition and release is serialised with startup recovery by the root lock.
    func claim(_ ticket: JobTicket, in db: SQLiteConnection) throws {
        let lane = JobLane(method: ticket.method)
        guard let lease = try JobLaneLease(lane, directory: directory) else {
            throw PersistenceError.conflict("Another coordinator owns this job lane")
        }
        // The pending closure retains the descriptor until commit, or releases it on rollback.
        db.afterCommit { [self] in ownedAttempts[ticket.attemptID] = lease }
    }

    func release(_ attemptID: UUID, in db: SQLiteConnection) {
        guard ownedAttempts[attemptID] != nil else { return }
        db.afterCommit { [self] in ownedAttempts[attemptID] = nil }
    }

    func owns(_ attemptID: UUID) -> Bool { ownedAttempts[attemptID] != nil }

    func liveJobLanes() throws -> Set<JobLane> {
        try Set(JobLane.allCases.filter { try JobLaneLease($0, directory: directory) == nil })
    }

    func withLock<T>(_ work: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        if depth == 0 {
            // Independent opens of the same root share this advisory lock. There is no replaceable lock file.
            while flock(directory.descriptor, LOCK_EX) != 0 {
                guard errno == EINTR else { throw PersistenceError.database("The library maintenance lock is unavailable") }
            }
        }
        depth += 1
        defer {
            depth -= 1
            if depth == 0 {
                _ = flock(directory.descriptor, LOCK_UN)
            }
        }
        try directory.requireCurrentPath()
        return try work()
    }
}
