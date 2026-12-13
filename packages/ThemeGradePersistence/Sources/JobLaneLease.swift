import Darwin
import Foundation

/// The database permits at most one nonterminal attempt in each lane.
enum JobLane: String, CaseIterable {
    case export, analysis

    init(method: String) { self = method == "export" ? .export : .analysis }
}

/// Keep the lock across maintenance calls while a worker is rendering or analysing.
/// The kernel drops it on process death. Empty lock files stay in place across attempts.
final class JobLaneLease {
    private let descriptor: Int32

    /// Only a conflicting lock denotes a live writer. A failed probe must stop recovery.
    init?(_ lane: JobLane, directory: LibraryDirectory) throws {
        let name = ".themegrade-\(lane.rawValue).lock"
        let fd = openat(directory.descriptor, name, O_RDONLY | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw PersistenceError.database("Cannot open the job ownership lock") }
        var facts = stat()
        guard fstat(fd, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG, facts.st_nlink == 1 else {
            close(fd)
            throw PersistenceError.conflict("The job ownership lock is not a private regular file")
        }
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let error = errno
            if error == EINTR { continue }
            close(fd)
            if error == EWOULDBLOCK { return nil }
            throw PersistenceError.database("Cannot verify ownership of the job lane")
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
