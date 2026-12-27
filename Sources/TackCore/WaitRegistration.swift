import Darwin
import Foundation
import Synchronization

/// The private folder a window watches for waiters arriving and leaving.
public final class WaitDirectory: Sendable {
    public let path: String
    fileprivate let root: Int32
    fileprivate let id: FileID

    /// Darwin gives the app and every shell of this user the same local cache directory, independent
    /// of TMPDIR. Its files are not aged out like those in the temporary directory.
    public static func current() throws(TackError) -> WaitDirectory {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let count = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, Int(PATH_MAX))
        guard count > 0 else { throw .io(operation: "confstr", path: "_CS_DARWIN_USER_CACHE_DIR", errno: errno) }
        guard count <= buffer.count else {
            throw .io(operation: "confstr", path: "_CS_DARWIN_USER_CACHE_DIR", errno: ENAMETOOLONG)
        }
        let cache = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        // /var is the system link to /private/var. Open the directory without following links.
        let path = cache.hasPrefix("/var/") ? "/private" + cache : cache
        return try WaitDirectory(at: URL(fileURLWithPath: path, isDirectory: true).appending(path: "Tack.wait"))
    }

    init(at url: URL) throws(TackError) {
        let path = url.filePath
        let parentPath = url.deletingLastPathComponent().filePath
        let parent = Darwin.open(parentPath, O_SEARCH | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard parent >= 0 else { throw .io(operation: "open", path: parentPath, errno: errno) }
        defer { close(parent) }
        let name = url.lastPathComponent
        if mkdirat(parent, name, 0o700) != 0, errno != EEXIST {
            throw .io(operation: "create", path: path, errno: errno)
        }
        let root = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
        do throws(TackError) {
            id = try checked(root, name: path, in: AT_FDCWD, path: path, mode: S_IFDIR | 0o700)
        } catch {
            close(root)
            throw error
        }
        self.root = root
        self.path = path
    }

    deinit { close(root) }

    /// Register under the board's writer lock. Only its owner may wait.
    func register(_ board: HeldBoard) throws(TackError) -> WaitRegistration.Result {
        var info = stat()
        guard fstat(board.root, &info) == 0 else { throw .io(operation: "stat", path: board.folder.path, errno: errno) }
        guard info.st_uid == geteuid() else { throw .io(operation: "wait", path: board.folder.path, errno: EACCES) }
        return try register(FileID(info))
    }

    func register(_ board: FileID) throws(TackError) -> WaitRegistration.Result {
        guard let result = try WaitRegistration.access(board, in: self, taking: true) else {
            throw .io(operation: "lock", path: path, errno: EIO)
        }
        return result
    }

    public enum Status: Equatable, Sendable {
        case waiting(pid_t)
        case nobody
        case unknown(TackError)
    }

    /// Ask who waits without creating a file or taking a lock.
    public func probe(_ board: FileID) -> Status {
        do throws(TackError) {
            if case .alreadyWaiting(let pid)? = try WaitRegistration.access(board, in: self, taking: false) {
                return .waiting(pid)
            }
            return .nobody
        } catch { return .unknown(error) }
    }

    fileprivate func check() throws(TackError) {
        _ = try checked(root, name: path, in: AT_FDCWD, path: path, mode: S_IFDIR | 0o700)
    }

    /// A change to a separate entry wakes directory watchers even when the lock file is reused.
    fileprivate func notify() throws(TackError) {
        try check()
        let name = ".change-\(UUID().uuidString)"
        guard mkdirat(root, name, 0o700) == 0 else { throw .io(operation: "create", path: "\(path)/\(name)", errno: errno) }
        guard unlinkat(root, name, AT_REMOVEDIR) == 0 else {
            throw .io(operation: "remove", path: "\(path)/\(name)", errno: errno)
        }
    }
}

/// Check the opened object itself and that the name still leads to it without a link.
private func checked(
    _ descriptor: Int32, name: String, in directory: Int32, path: String, mode: mode_t
) throws(TackError) -> FileID {
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw .io(operation: "stat", path: path, errno: errno) }
    guard info.st_uid == geteuid(), info.st_mode == mode else { throw .io(operation: "check", path: path, errno: EACCES) }
    if mode & S_IFMT == S_IFREG, info.st_nlink != 1 { throw .io(operation: "check", path: path, errno: EMLINK) }
    let id = FileID(info)
    switch checkEntry(name, in: directory, against: id) {
    case .made: return id
    case .replaced: throw .replaced(operation: "check", path: path)
    case .lookupFailed(let failure): throw .io(operation: "stat", path: path, errno: failure)
    }
}

/// One process waiting for one board. The kernel releases its lock if the process dies.
public final class WaitRegistration: Sendable {
    public enum Result: Sendable {
        case registered(WaitRegistration)
        case alreadyWaiting(pid_t)
    }

    /// Closing any descriptor of the same file releases this process's record locks on it.
    /// Keep probes, opens and closes together, including those from other windows.
    private struct Held: Sendable {
        let directory: WaitDirectory
        let board: FileID
        let descriptor: Int32
        let token = UUID()
    }

    private static let held = Mutex<[FileID: Held]>([:])
    private let file: FileID
    private let token: UUID

    private init(file: FileID, token: UUID) {
        self.file = file
        self.token = token
    }

    deinit { try? end() }

    /// Nil means a probe found nobody. A registration either takes the lock or names its holder.
    fileprivate static func access(_ board: FileID, in directory: WaitDirectory, taking: Bool) throws(TackError) -> Result? {
        try held.withLock { files throws(TackError) -> Result? in
            try directory.check()
            let name = "\(board.device)-\(board.inode).lock"
            let path = "\(directory.path)/\(name)"
            let root = directory.root
            let local = files.first { $0.value.directory.id == directory.id && $0.value.board == board }
            if let (file, owner) = local {
                let found = try checked(owner.descriptor, name: name, in: root, path: path, mode: S_IFREG | 0o600)
                guard found == file else { throw .replaced(operation: "check", path: path) }
                return .alreadyWaiting(getpid())
            }

            var info = stat()
            var flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_UNIQUE
            var existing: FileID?
            if fstatat(root, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
                guard info.st_mode & S_IFMT != S_IFLNK else { throw .io(operation: "open", path: path, errno: ELOOP) }
                guard info.st_mode & S_IFMT == S_IFREG else { throw .io(operation: "check", path: path, errno: EACCES) }
                guard info.st_nlink == 1, files[FileID(info)] == nil else { throw .io(operation: "check", path: path, errno: EMLINK) }
                existing = FileID(info)
            } else {
                guard errno == ENOENT else { throw .io(operation: "stat", path: path, errno: errno) }
                guard taking else { return nil }
                flags |= O_CREAT | O_EXCL
            }
            let descriptor = openat(root, name, flags, 0o600)
            guard descriptor >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
            var keep = false
            defer { if !keep { close(descriptor) } }
            let file = try checked(descriptor, name: name, in: root, path: path, mode: S_IFREG | 0o600)
            guard existing == nil || existing == file else { throw .replaced(operation: "open", path: path) }

            while true {
                var lock = flock()
                lock.l_type = Int16(F_WRLCK)
                lock.l_whence = Int16(SEEK_SET)
                if taking {
                    if fcntl(descriptor, F_SETLK, &lock) == 0 {
                        _ = try checked(descriptor, name: name, in: root, path: path, mode: S_IFREG | 0o600)
                        try directory.notify()
                        let owner = Held(directory: directory, board: board, descriptor: descriptor)
                        files[file] = owner
                        keep = true
                        return .registered(WaitRegistration(file: file, token: owner.token))
                    }
                    if errno == EINTR { continue }
                    guard errno == EAGAIN else { throw .io(operation: "lock", path: path, errno: errno) }
                }
                if fcntl(descriptor, F_GETLK, &lock) == -1 {
                    if errno == EINTR { continue }
                    throw .io(operation: "get lock", path: path, errno: errno)
                }
                _ = try checked(descriptor, name: name, in: root, path: path, mode: S_IFREG | 0o600)
                try directory.check()
                if lock.l_type != Int16(F_UNLCK) {
                    // A shared lock or one without a process id is not a waiter's registration.
                    guard lock.l_type == Int16(F_WRLCK), lock.l_pid > 0 else {
                        throw .io(operation: "get lock", path: path, errno: EINVAL)
                    }
                    return .alreadyWaiting(lock.l_pid)
                }
                if !taking { return nil }
                // The holder left between F_SETLK and F_GETLK. Try to take its place.
            }
        }
    }

    /// End under the board's writer lock. Close before waking anyone who may ask who waits.
    public func end() throws(TackError) {
        try Self.held.withLock { files throws(TackError) in
            guard let owner = files[file], owner.token == token else { return }
            files[file] = nil
            let result = close(owner.descriptor)
            let failure = errno
            try owner.directory.notify()
            if result != 0 {
                let name = "\(owner.board.device)-\(owner.board.inode).lock"
                throw .io(operation: "close", path: "\(owner.directory.path)/\(name)", errno: failure)
            }
        }
    }
}
