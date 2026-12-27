import Darwin
import Foundation

/// What the commands that read and collect comments do.
extension BoardFolder {
    /// The comments on every sheet and the batches they were sent in, as `tack comments` lists them.
    public func comments() throws(TackError) -> CommentsOutput {
        try listing(try read())
    }

    /// The batch `number` as it was sent, whether a waiter claimed it or not. Writes nothing.
    public func replay(_ number: Int64) throws(TackError) -> WaitOutput {
        guard let output = try comments().wait(batch: number, new: false) else { throw .batchNotFound(number, board: path) }
        return output
    }

    /// Claims the oldest batch no waiter took, or sleeps until one is sent and claims that. Fails with wait-timeout once
    /// `deadline` has passed without one: a deadline in the past looks once. Meanwhile the process is the one that waits for the
    /// board in `directory`, which Send asks; when another one is, fails with already-waiting.
    ///
    /// The wait is for the folder at the board's path when it starts. It fails with board-not-found once that path leads nowhere
    /// or to another folder, which is looked at again right before the batch is claimed: a folder moved between that look and the
    /// write still gets it claimed. A batch claimed is given back even when the board goes just after. A board the process cannot
    /// write to, or that another user owns, fails with io at once.
    public func wait(until deadline: ContinuousClock.Instant, in directory: WaitDirectory) throws(TackError) -> WaitOutput {
        try withHeldBoard { held, _ throws(TackError) in
            guard faccessat(held.root, ".", W_OK | X_OK, AT_EACCESS) == 0 else { throw .io(operation: "wait", path: path, errno: errno) }
            var registration: WaitRegistration?
            var claimed: WaitOutput?
            var seen: BoardFileStamp?
            do throws(TackError) {
                _ = try BoardWait.run(at: url, until: deadline) { _, original, last throws(TackError) -> WaitOutput? in
                    _ = try held.identity(expecting: original)
                    // Images stored and changes in the folders above wake a waiter too.
                    let stamp = BoardFileStamp(in: held.root)
                    if registration != nil, !last, stamp != nil, stamp == seen { return nil }
                    seen = stamp
                    return try withExclusiveLock(on: held.root) { () throws(TackError) -> WaitOutput? in
                        if registration == nil {
                            switch try directory.register(held) {
                            case .registered(let own): registration = own
                            case .alreadyWaiting(let process): throw .alreadyWaiting(process: process, board: path)
                            }
                        }
                        claimed = try claimBatch(in: held.root, ifStill: original)
                        // Its place is free even when this fails: only a window that shows who waits is not told.
                        if claimed != nil || last { try? registration?.end() }
                        return claimed
                    }
                }
            } catch {
                // What ended the wait is told, not that a window was not.
                if let registration { try? withExclusiveLock(on: held.root) { () throws(TackError) in try registration.end() } }
                if let claimed { return claimed }
                throw error
            }
            guard let claimed else { throw .waitTimeout(board: path) }
            return claimed
        }
    }

    /// Claims the oldest batch no waiter took on the board in the folder `root` is open on, whose lock the caller holds, and gives
    /// it once that is written. Nil, with nothing written, without one. Fails with board-not-found when the board's path does not
    /// lead to `original` right before board.json is replaced. `beforeWriting`, for tests, runs before that look.
    func claimBatch(in root: Int32, ifStill original: FileID, beforeWriting: () -> Void = {}) throws(TackError) -> WaitOutput? {
        var number: Int64?
        let board = try rewriteLockedBoard(in: root, ifStill: original) { board throws(TackError) -> Board? in
            guard let queued = board.comments.batches.first(where: { $0.claimedRevision == nil }) else { return nil }
            number = queued.number
            let claimed = try refusing { () throws(CommentRefusal) in try board.comments.claiming(after: board.revision) }
            beforeWriting()
            return board.putting(claimed)
        }
        guard let number else { return nil }
        guard let output = try listing(board).wait(batch: number, new: true) else {
            preconditionFailure("the board \(path) lacks the batch \(number) just claimed")
        }
        return output
    }
}

/// Tells one board.json from the one before it without reading it.
private struct BoardFileStamp: Equatable {
    private let file: FileID
    private let size: off_t
    private let seconds: Int
    private let nanoseconds: Int

    /// Nil when it cannot be looked up in the folder `root` is open on: reading it tells why.
    init?(in root: Int32) {
        var info = stat()
        guard fstatat(root, "board.json", &info, 0) == 0 else { return nil }
        file = FileID(info)
        size = info.st_size
        (seconds, nanoseconds) = (info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec)
    }
}
