import Darwin
import Dispatch
import Synchronization
import TackCore

/// Whether a process waits for this board. A window keeps one watch while its Comments card is visible.
public final class WaiterWatch: Sendable {
    private let board: FileID
    private let directory: @Sendable () throws -> WaitDirectory
    private let onChange: @MainActor @Sendable (CommentWaiter) -> Void
    private let queue = DispatchQueue(label: "tack.waiter-watch")

    /// Each pair of sources belongs to one look at the lock. A cancelled source can still have an event in flight.
    private final class Look: Sendable {}

    private struct Watches: Sendable {
        let look: Look
        var folder: (any DispatchSourceFileSystemObject)?
        var holder: (any DispatchSourceProcess)?

        func cancel() {
            folder?.cancel()
            holder?.cancel()
        }
    }

    /// The main thread can stop the watch without waiting for a file operation on the queue.
    private let watches = Mutex<Watches?>(Watches(look: Look()))
    @MainActor private var last: CommentWaiter?

    /// Gives the first status and each change on the main actor.
    @MainActor
    public convenience init(_ board: FileID, onChange: @escaping @MainActor @Sendable (CommentWaiter) -> Void) {
        self.init(board, directory: { try WaitDirectory.current() }, onChange: onChange)
    }

    @MainActor
    init(_ board: FileID, directory: @escaping @Sendable () throws -> WaitDirectory,
         onChange: @escaping @MainActor @Sendable (CommentWaiter) -> Void) {
        self.board = board
        self.directory = directory
        self.onChange = onChange
        queue.async { [weak self] in self?.start() }
    }

    /// No more calls, including a status on its way to the main actor.
    @MainActor
    public func stop() { cancel() }

    deinit { cancel() }

    private func cancel() {
        watches.withLock {
            $0?.cancel()
            $0 = nil
        }
    }

    /// A folder change or a process exit says only to ask again. Even the same pid can be another waiter.
    private func start(after previous: Look? = nil) {
        let look = Look()
        let active = watches.withLock { current in
            guard let held = current, previous == nil || held.look === previous else { return false }
            held.cancel()
            current = Watches(look: look)
            return true
        }
        guard active else { return }
        guard let directory = try? self.directory() else { return report(.unknown) }
        let descriptor = open(directory.path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard descriptor >= 0 else { return report(.unknown) }

        let folder = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .revoke], queue: queue)
        folder.setCancelHandler { close(descriptor) }
        folder.setEventHandler { [weak self] in self?.start(after: look) }
        folder.setRegistrationHandler { [weak self] in self?.probe(directory, for: look) }
        watches.withLock { current in
            if current?.look === look { current?.folder = folder } else { folder.cancel() }
            folder.activate()
        }
    }

    /// Probe only once the folder watch is armed. With a holder, check again once its exit watch is armed too.
    private func probe(_ directory: WaitDirectory, for look: Look, watching pid: pid_t? = nil) {
        guard watches.withLock({ $0?.look === look }) else { return }
        switch directory.probe(board) {
        case .nobody:
            // The process may still be alive, or its number may already belong to someone else.
            if pid != nil {
                watches.withLock { current in
                    current?.holder?.cancel()
                    current?.holder = nil
                }
            }
            report(.absent)
        case .unknown: report(.unknown)
        case .waiting(let owner):
            if let pid {
                if pid == owner { report(.waiting) } else { start(after: look) }
                return
            }
            let holder = DispatchSource.makeProcessSource(identifier: owner, eventMask: .exit, queue: queue)
            holder.setEventHandler { [weak self] in self?.start(after: look) }
            holder.setRegistrationHandler { [weak self] in self?.probe(directory, for: look, watching: owner) }
            watches.withLock { current in
                if current?.look === look { current?.holder = holder } else { holder.cancel() }
                holder.activate()
            }
        }
    }

    private func report(_ status: CommentWaiter) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.watches.withLock({ $0 != nil }), self.last != status else { return }
                self.last = status
                self.onChange(status)
            }
        }
    }
}
