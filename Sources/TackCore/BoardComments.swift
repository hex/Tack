import Darwin

/// One comment as a change left it, with what puts the change back or makes it again.
public struct CommentChange: Equatable, Sendable {
    /// The board written.
    public let board: Board
    /// The comment and its picture before the change; nil for one it put on the board.
    public let before: CommentReview?
    /// The comment and its picture after the change; nil for one it took off.
    public let after: CommentReview?
}

/// A change made by hand to an Open comment, which is as the person saw it on the side it comes from.
public enum OpenCommentChange: Hashable, Sendable {
    /// It goes on the board.
    case putting(CommentReview)
    /// It comes off.
    case taking(CommentReview)
    /// It gets the words, place and drawings the other one has.
    case changing(CommentReview, to: CommentReview)

    /// The change that takes this one back.
    public var reversed: OpenCommentChange {
        switch self {
        case .putting(let seen): .taking(seen)
        case .taking(let seen): .putting(seen)
        case .changing(let seen, to: let next): .changing(next, to: seen)
        }
    }

    /// The comment as the change leaves it, or as it takes it off.
    public var comment: CommentReview {
        switch self {
        case .putting(let seen), .taking(let seen), .changing(_, to: let seen): seen
        }
    }

    /// Whether `comments` are as the change leaves them, as far as the change goes.
    func isMade(on comments: Comments) -> Bool {
        switch self {
        case .putting(let seen), .changing(_, to: let seen): comments.items.contains(seen.item)
        case .taking(let seen): !comments.items.contains { $0.number == seen.item.number }
        }
    }
}

/// The batch Send made of the Open comments.
public struct SentComments: Equatable, Sendable {
    /// How the batch gets to an agent.
    public enum Delivery: Equatable, Sendable {
        /// The process of this id waits for the board, and takes this batch next.
        case waiter(pid_t)
        /// Nobody waits, or who does takes an earlier batch: the person gives the message to an agent.
        case message
        /// Whether anyone waits could not be told, for this reason: the batch is queued, and the person can give the message
        /// to an agent.
        case unknown(TackError)
    }

    /// The board written.
    public let board: Board
    public let batch: Int64
    /// The batch as text to paste.
    public let message: String
    public let delivery: Delivery
    /// Whether a process waits for the board, for this batch or for an earlier one.
    public let isWaitedFor: Bool
}

/// Every one of these is one transaction in the folder at the board's path when it starts, as `mark` is. Whatever else
/// changed on the board since the person saw it stays, and a refusal writes nothing. Given `shown`, the folder the caller
/// means, another one at the board's path fails it with board-not-found first.
extension BoardFolder {
    /// Adds an Open comment on the picture `panel`, at a pixel of it or on the whole, under the next number, which nothing else
    /// ever gets. `seen` is the picture as the person saw it: it may have moved or taken another label since, but fails with
    /// comment-changed when it shows another image, and with panel-not-found when it is gone. `onAdding` is given the comment
    /// under its number just before the board is written, which can still fail.
    public func addComment(
        _ text: String, on panel: PanelID, seen: CommentTarget, at: CommentPixel? = nil, drawings: [CommentDrawing] = [],
        in shown: FileID? = nil, onAdding: (CommentReview) -> Void = { _ in }
    ) throws(TackError) -> CommentChange {
        let (before, after) = try rewriteComments(in: shown) { board, pictures throws(CommentRefusal) in
            let next = try board.comments.adding(
                text, on: panel, seen: seen, at: at, drawings: drawings, in: pictures, after: board.revision)
            if let added = board.putting(next).openComment(board.comments.nextNumber) { onAdding(added) }
            return next
        }
        return CommentChange(board: after, before: nil, after: after.openComment(before.comments.nextNumber))
    }

    /// Gives the Open comment `seen` other words, another place, other drawings or several of them at once; one left out keeps
    /// what it has. Nil, with nothing written, when it has them already, the words byte for byte. Fails with comment-changed
    /// when the comment is no longer as it was seen.
    public func changeComment(
        _ seen: CommentReview, text: String? = nil, place: CommentPlacing = .kept, drawings: [CommentDrawing]? = nil,
        in shown: FileID? = nil
    ) throws(TackError) -> CommentChange? {
        let (before, after) = try rewriteComments(in: shown) { board, pictures throws(CommentRefusal) in
            try board.comments.changing(seen, text: text, place: place, drawings: drawings, in: pictures, after: board.revision)
        }
        guard after.revision != before.revision else { return nil }
        return CommentChange(board: after, before: before.openComment(seen.item.number), after: after.openComment(seen.item.number))
    }

    /// Takes the Open comment `seen` off the board. Its number stays spent. Fails with comment-changed when it is no longer as
    /// it was seen.
    public func removeComment(_ seen: CommentReview, in shown: FileID? = nil) throws(TackError) -> CommentChange {
        let (before, after) = try rewriteComments(in: shown) { board, pictures throws(CommentRefusal) in
            try board.comments.removing(seen, in: pictures, after: board.revision)
        }
        return CommentChange(board: after, before: before.openComment(seen.item.number), after: nil)
    }

    /// Puts the Open comment `seen`, once removed, back under its own number, leaving the numbers to come as they are. Fails
    /// with comment-changed when the board has a comment of that number, and with panel-not-found when its picture is gone.
    public func restoreComment(_ seen: CommentReview, in shown: FileID? = nil) throws(TackError) -> CommentChange {
        let (_, after) = try rewriteComments(in: shown) { board, pictures throws(CommentRefusal) in
            try board.comments.restoring(seen, in: pictures, after: board.revision)
        }
        return CommentChange(board: after, before: nil, after: after.openComment(seen.item.number))
    }

    /// Makes `change` as the functions above do.
    func make(_ change: OpenCommentChange, in shown: FileID?) throws(TackError) -> Board {
        switch change {
        case .putting(let seen): return try restoreComment(seen, in: shown).board
        case .taking(let seen): return try removeComment(seen, in: shown).board
        case .changing(let seen, to: let next):
            guard let changed = try changeComment(
                seen, text: next.item.text, place: CommentPlacing(next.item.at), drawings: next.item.drawings, in: shown
            ) else {
                preconditionFailure("comment \(seen.item.number) is to get the words and the place it has")
            }
            return changed.board
        }
    }

    /// Send: makes one batch of all the Open comments, each with its sheet, label and image as they are now. `reviewed` are the
    /// ones the person saw, in number order. Fails with comment-changed when those of the board are others by now, or one's
    /// words, drawings, label, sheet or image changed. Nil, with nothing written, when there are none.
    public func sendComments(_ reviewed: [CommentReview], in shown: FileID? = nil) throws(TackError) -> SentComments? {
        try sendComments(reviewed, in: shown) { board in
            do throws(TackError) {
                return try WaitDirectory.current().probe(board)
            } catch {
                return .unknown(error)
            }
        }
    }

    /// As `sendComments(_:in:)`, where `whoWaits` is asked for the board's folder, under the lock waiters come and go under.
    func sendComments(
        _ reviewed: [CommentReview], in shown: FileID?, asking whoWaits: (FileID) -> WaitDirectory.Status
    ) throws(TackError) -> SentComments? {
        var status = WaitDirectory.Status.nobody
        let (before, after) = try rewriteComments(in: shown) { board, pictures throws(CommentRefusal) in
            try board.comments.sending(reviewed, in: pictures, after: board.revision)
        } onChange: { status = whoWaits($0) }
        guard after.revision != before.revision else { return nil }
        let number = before.comments.nextBatch
        guard let output = try listing(after).wait(batch: number, new: false) else {
            preconditionFailure("the board \(path) lacks the batch \(number) just sent")
        }
        let delivery: SentComments.Delivery = switch status {
        case .waiting(let process) where before.comments.requiredRevisions == 0: .waiter(process)
        case .waiting, .nobody: .message
        case .unknown(let error): .unknown(error)
        }
        let isWaitedFor = if case .waiting = status { true } else { false }
        return SentComments(board: after, batch: number, message: output.message, delivery: delivery, isWaitedFor: isWaitedFor)
    }

    /// Writes the comments `change` makes of the board's, given with its pictures, as one transaction. Comments that stay as they
    /// were write nothing. `onChange` is given the board's folder just before the others are written, which can still fail.
    /// Returns the board read and the board as it is then.
    private func rewriteComments(
        in shown: FileID?, _ change: (Board, [PanelID: CommentTarget]) throws(CommentRefusal) -> Comments,
        onChange: (FileID) -> Void = { _ in }
    ) throws(TackError) -> (before: Board, after: Board) {
        try withHeldBoard { held, checked throws(TackError) in
            let folder = try held.identity(expecting: shown)
            var before = checked
            let after = try rewriteBoard(in: held.root) { board throws(TackError) -> Board? in
                before = board
                let next = try refusing { () throws(CommentRefusal) in
                    try change(board, CommentTarget.pictures(in: board.sheets))
                }
                guard next != board.comments else { return nil }
                onChange(folder)
                return board.putting(next)
            }
            return (before, after)
        }
    }

    /// The comments of `board`, this folder's.
    func listing(_ board: Board) throws(TackError) -> CommentsOutput {
        try refusing { () throws(CommentRefusal) in
            try CommentsOutput(
                board: path, revision: board.revision, comments: board.comments, pictures: CommentTarget.pictures(in: board.sheets))
        }
    }

    /// What `body` gives; what it refuses is refused for this board.
    func refusing<Value>(_ body: () throws(CommentRefusal) -> Value) throws(TackError) -> Value {
        do throws(CommentRefusal) {
            return try body()
        } catch {
            throw .comments(error, board: path)
        }
    }
}

extension Board {
    /// The Open comments across all sheets by number, each with its picture.
    public var openComments: [CommentReview] {
        let pictures = CommentTarget.pictures(in: sheets)
        return comments.items.compactMap { item in
            item.state == .open ? pictures[item.panel].map { CommentReview(item: item, target: $0) } : nil
        }
    }

    /// The Open comment `number` and the picture it is on; nil without one.
    public func openComment(_ number: Int64) -> CommentReview? { openComments.first { $0.item.number == number } }
}
