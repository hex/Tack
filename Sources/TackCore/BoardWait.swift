import Darwin
import Foundation

/// Waits on the calling thread for a change to a board folder or the path to it.
/// SIGINT and SIGTERM keep their default action. On exit the kernel closes the queue and all the descriptors.
public enum BoardWait {
    /// Calls the look with the open folder, its identity and whether this is the last look at the deadline.
    /// The folder stays open for the whole wait. A look may lock it, but must release the lock before returning.
    /// A result ends the wait. Nil at the deadline gives nil, including on the only look for a zero timeout.
    public static func run<Value>(
        at url: URL, until deadline: ContinuousClock.Instant,
        look: (_ root: Int32, _ original: FileID, _ last: Bool) throws(TackError) -> Value?
    ) throws(TackError) -> Value? {
        let path = url.filePath
        let root = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw failure(errno, opening: path, board: path) }
        defer { close(root) }
        let original = try FileID(of: root, path: path)
        let queue = kqueue()
        guard queue >= 0 else { throw .io(operation: "kqueue", path: path, errno: errno) }
        var ancestors: [Int32] = []
        defer {
            close(queue)
            for descriptor in ancestors { close(descriptor) }
        }
        try watch(root, path: path, queue: queue)

        // A link's parent sees the link change. The resolved parents see moves on the way to its target.
        guard let resolved = realpath(path, nil) else { throw failure(errno, opening: path, board: path) }
        let physical = String(cString: resolved)
        free(resolved)
        var watched: Set<FileID> = [original]
        for board in [path, physical] {
            var parent = board
            while parent != "/" {
                parent = (parent as NSString).deletingLastPathComponent
                let descriptor = Darwin.open(parent, O_EVTONLY | O_DIRECTORY | O_CLOEXEC)
                guard descriptor >= 0 else { throw failure(errno, opening: parent, board: path) }
                ancestors.append(descriptor)
                let id = try FileID(of: descriptor, path: parent)
                if watched.insert(id).inserted {
                    try watch(descriptor, path: parent, queue: queue)
                } else {
                    ancestors.removeLast()
                    close(descriptor)
                }
            }
            if physical.utf8.elementsEqual(path.utf8) { break }
        }
        try armDeadline(deadline, path: path, queue: queue)

        while true {
            try confirm(original, at: path)
            let last = ContinuousClock.now >= deadline
            let result = try look(root, original, last)
            if result != nil || last {
                try confirm(original, at: path)
                return result
            }
            try wake(queue, path: path, until: deadline)
        }
    }

    private static func failure(_ code: Int32, opening path: String, board: String) -> TackError {
        switch code {
        case ENOENT, ENOTDIR, ELOOP: .boardNotFound(path: board)
        default: .io(operation: "open", path: path, errno: code)
        }
    }

    private static func confirm(_ original: FileID, at path: String) throws(TackError) {
        var info = stat()
        guard stat(path, &info) == 0 else { throw failure(errno, opening: path, board: path) }
        guard FileID(info) == original else { throw .boardNotFound(path: path) }
    }

    private static func watch(_ descriptor: Int32, path: String, queue: Int32) throws(TackError) {
        var change = kevent64_s()
        change.ident = UInt64(descriptor)
        change.filter = Int16(EVFILT_VNODE)
        change.flags = UInt16(EV_ADD | EV_CLEAR)
        change.fflags = UInt32(NOTE_WRITE | NOTE_RENAME | NOTE_DELETE | NOTE_REVOKE)
        try arm(&change, path: path, queue: queue)
    }

    /// The one-shot timer and the deadline both count the time the Mac spends asleep.
    private static func armDeadline(_ deadline: ContinuousClock.Instant, path: String, queue: Int32) throws(TackError) {
        let now = mach_continuous_time()
        let remaining = ContinuousClock.now.duration(to: deadline)
        guard remaining > .zero else { return }
        var scale = mach_timebase_info_data_t()
        guard mach_timebase_info(&scale) == KERN_SUCCESS, scale.numer != 0 else {
            throw .io(operation: "mach_timebase_info", path: path, errno: EIO)
        }
        let (seconds, attoseconds) = remaining.components
        let nanos = Int128(seconds) * 1_000_000_000 + (Int128(attoseconds) + 999_999_999) / 1_000_000_000
        let ticks = (nanos * Int128(scale.denom) + Int128(scale.numer) - 1) / Int128(scale.numer)
        var change = kevent64_s()
        change.filter = Int16(EVFILT_TIMER)
        change.flags = UInt16(EV_ADD | EV_ONESHOT)
        change.fflags = UInt32(NOTE_ABSOLUTE | NOTE_MACHTIME | NOTE_MACH_CONTINUOUS_TIME)
        change.data = Int64(clamping: Int128(now) + ticks)
        try arm(&change, path: path, queue: queue)
    }

    private static func arm(_ change: inout kevent64_s, path: String, queue: Int32) throws(TackError) {
        while kevent64(queue, &change, 1, nil, 0, 0, nil) == -1 {
            if errno != EINTR { throw .io(operation: "kevent", path: path, errno: errno) }
        }
    }

    /// Bound the call itself by the time left, even if the one-shot timer fired a tick early.
    private static func wake(_ queue: Int32, path: String, until deadline: ContinuousClock.Instant) throws(TackError) {
        var event = kevent64_s()
        while true {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { return }
            let (seconds, attoseconds) = remaining.components
            var timeout = timespec(tv_sec: Int(seconds), tv_nsec: Int(attoseconds / 1_000_000_000))
            if kevent64(queue, nil, 0, &event, 1, 0, &timeout) >= 0 { break }
            if errno != EINTR { throw .io(operation: "kevent", path: path, errno: errno) }
        }
        if event.flags & UInt16(EV_ERROR) != 0 {
            throw .io(operation: "kevent", path: path, errno: Int32(clamping: event.data))
        }
    }
}
