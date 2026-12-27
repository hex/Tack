import Darwin
import Foundation

extension URL {
    /// The file system path, without percent encoding or a trailing slash.
    public var filePath: String {
        let path = path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

func readFile(_ path: String) throws(TackError) -> Data {
    try readFile(path, in: AT_FDCWD, path: path)
}

/// Reads the file `name` names in the folder `directory` is open on. Errors name `path`.
func readFile(_ name: String, in directory: Int32, path: String) throws(TackError) -> Data {
    let descriptor = openat(directory, name, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
    defer { close(descriptor) }
    return try readToEnd(descriptor, path: path)
}

/// Reads the file `descriptor` is open on from its read position to its end. Errors name `path`.
func readToEnd(_ descriptor: Int32, path: String) throws(TackError) -> Data {
    var contents = Data()
    // Room for the whole file at once: grown as it is read, the bytes would be held twice over while
    // they are moved to a larger buffer.
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw .io(operation: "read", path: path, errno: errno) }
    contents.reserveCapacity(Int(info.st_size))
    var buffer = [UInt8](repeating: 0, count: 1 << 16)
    while true {
        let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        if count < 0 {
            if errno == EINTR { continue }
            throw .io(operation: "read", path: path, errno: errno)
        }
        if count == 0 { return contents }
        contents.append(contentsOf: buffer[0..<count])
    }
}

/// A file's or folder's identity: its device and inode. A folder deleted and made again at the same path is
/// another folder.
public struct FileID: Hashable, Sendable {
    let device: dev_t
    let inode: ino_t

    init(device: dev_t, inode: ino_t) {
        self.device = device
        self.inode = inode
    }

    public init(_ info: stat) {
        self.init(device: info.st_dev, inode: info.st_ino)
    }

    /// The identity of the file `descriptor` is open on. Errors name `path`.
    init(of descriptor: Int32, path: String) throws(TackError) {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw .io(operation: "stat", path: path, errno: errno) }
        self.init(info)
    }

    /// Fails unless `path`, a board's, leads to this folder, links followed: with board-not-found when it leads
    /// nowhere or to another one, as when a link to it was switched, and with io "open" when it cannot be looked
    /// up. Errors name `path`.
    public func confirmBoard(at path: String) throws(TackError) {
        var info = stat()
        guard stat(path, &info) == 0 else {
            let failure = errno
            throw failure == ENOENT ? .boardNotFound(path: path) : .io(operation: "open", path: path, errno: failure)
        }
        guard FileID(info) == self else { throw .boardNotFound(path: path) }
    }
}

/// What the entry a name has in a folder is, set against a file or folder this library made.
enum EntryCheck: Equatable {
    /// The entry is the one made.
    case made
    /// Another entry has the name.
    case replaced
    /// The name could not be looked up; `errno` says why, ENOENT when nothing has it.
    case lookupFailed(errno: Int32)
}

/// What the entry `name` names in the folder `directory` is open on, a link not followed, is, set
/// against the file `id` identifies.
func checkEntry(_ name: String, in directory: Int32, against id: FileID) -> EntryCheck {
    var entry = stat()
    guard fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else { return .lookupFailed(errno: errno) }
    return FileID(entry) == id ? .made : .replaced
}

/// Creates the file `name` names in the folder `directory` is open on, which must not exist, writes
/// `contents` and flushes it with F_FULLFSYNC, through the drive's own cache to permanent storage.
/// Data fsynced on the same device before this is persisted too. Removes the file on failure. Gives
/// the identity of the file it made. Errors name `path`.
@discardableResult
func writeNewFile(_ name: String, in directory: Int32, path: String, contents: Data) throws(TackError) -> FileID {
    let descriptor = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else { throw .io(operation: "create", path: path, errno: errno) }
    var failure: TackError?
    contents.withUnsafeBytes { bytes in
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < bytes.count {
            let written = write(descriptor, base + offset, bytes.count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                failure = .io(operation: "write", path: path, errno: errno)
                return
            }
            offset += written
        }
    }
    if failure == nil, fcntl(descriptor, F_FULLFSYNC) == -1 {
        failure = .io(operation: "flush", path: path, errno: errno)
    }
    var made = stat()
    if failure == nil, fstat(descriptor, &made) != 0 {
        failure = .io(operation: "stat", path: path, errno: errno)
    }
    close(descriptor)
    if let failure {
        unlinkat(directory, name, 0)
        throw failure
    }
    return FileID(made)
}
