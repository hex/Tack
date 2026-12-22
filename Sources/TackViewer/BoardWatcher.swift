import Darwin
import Dispatch
import Foundation
import TackCore
import Synchronization

/// Reads a board, then reads it again after every change to its folder, off the main thread.
/// Every read, good or bad, goes to `onRead` on the watcher's own serial queue, in order.
///
/// A change is an entry added to, removed from or renamed in the board folder (writers replace
/// board.json by renaming a temporary file over it), or the folder itself renamed or deleted.
/// The watcher holds the folder at the board's path when it starts. While the path leads anywhere
/// else, every read reports board-not-found, also when a folder has been made again there: a new
/// watcher follows that one. A board whose folder is missing at the start gets one reading, which
/// reports it.
public final class BoardWatcher: Sendable {
    private let queue = DispatchQueue(label: "tack.board-watcher")
    private let source: (any DispatchSourceFileSystemObject)?
    private let stopped = Atomic(false)

    public init(boardAt url: URL, onRead: @escaping @Sendable (Result<BoardSnapshot, TackError>) -> Void) {
        let path = url.path(percentEncoded: false)
        let descriptor = open(path, O_EVTONLY | O_CLOEXEC)
        let read: @Sendable () -> Result<BoardSnapshot, TackError>
        if descriptor >= 0 {
            var info = stat()
            precondition(fstat(descriptor, &info) == 0, "fstat of the open folder \(path) failed: \(String(cString: strerror(errno)))")
            let folderID = FolderID(info)
            read = { readBoard(at: url, from: folderID) }
            source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: queue)
        } else {
            let failure = errno
            let error: TackError = failure == ENOENT
                ? .boardNotFound(path: path) : .io(operation: "open", path: path, errno: failure)
            read = { .failure(error) }
            source = nil
        }
        let deliver: @Sendable () -> Void = { [weak self] in
            guard let self, !stopped.load(ordering: .sequentiallyConsistent) else { return }
            onRead(read())
        }
        if let source {
            source.setEventHandler(handler: deliver)
            source.setCancelHandler { close(descriptor) }
            source.activate()
        }
        // Queued after the source starts, so a change during this first read brings another.
        queue.async(execute: deliver)
    }

    /// Stops watching. When this returns no reading is under way and `onRead` is not called again.
    /// It waits for a reading under way to finish, so `onRead` must not call it.
    public func stop() {
        dispatchPrecondition(condition: .notOnQueue(queue))
        stopped.store(true, ordering: .sequentiallyConsistent)
        source?.cancel()
        queue.sync {}
    }

    deinit {
        source?.cancel()
    }
}

/// Reads the board at `url`, then checks that the path still leads to the folder `folderID` names.
/// The check comes last, so a board read from a folder made at the path since is never taken for
/// the folder held: the path no longer leads to it.
private func readBoard(at url: URL, from folderID: FolderID) -> Result<BoardSnapshot, TackError> {
    let reading = Result { () throws(TackError) -> BoardSnapshot in
        let folder = try BoardFolder.open(at: url)
        return BoardSnapshot(folder: folder, board: try folder.read(), folderID: folderID)
    }
    let path = url.path(percentEncoded: false)
    var info = stat()
    guard stat(path, &info) == 0 else {
        let failure = errno
        return .failure(failure == ENOENT ? .boardNotFound(path: path) : .io(operation: "open", path: path, errno: failure))
    }
    guard FolderID(info) == folderID else { return .failure(.boardNotFound(path: path)) }
    return reading
}
