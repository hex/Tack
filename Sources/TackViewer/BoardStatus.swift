import Darwin
import TackCore

/// Which folder a board was read from. A folder deleted and made again at the same path is another
/// folder.
public struct FolderID: Hashable, Sendable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }
}

/// A board as read from its folder at one moment.
public struct BoardSnapshot: Sendable {
    public let folder: BoardFolder
    public let board: Board
    public let folderID: FolderID
}

/// The board a window shows and the problem line beside it, built from every reading of board.json.
/// A newer revision of the folder on screen replaces the board on screen, and so does any revision
/// of another folder at the board's path: that is a new board. A failed read or an older revision is
/// a problem, and the last good board stays on screen; a good read at the revision on screen or
/// newer clears it.
public struct BoardStatus: Sendable {
    public enum Update: Hashable, Sendable {
        case unchanged
        /// The problem line changed; the board on screen did not.
        case problemChanged
        /// Another board replaced the one on screen and cleared the problem line. `fit` is true for a
        /// board's first revision with rounds: the board on screen had none, or came from another folder.
        case board(fit: Bool)
    }

    /// The board on screen: nil until a read succeeds.
    public private(set) var shown: BoardSnapshot?
    /// Why the board on screen may differ from the one on disk; nil when it does not.
    public private(set) var problem: TackError?

    public init() {}

    public var board: Board? { shown?.board }

    public mutating func apply(_ reading: Result<BoardSnapshot, TackError>) -> Update {
        switch reading {
        case .failure(let error):
            return report(error)
        case .success(let snapshot):
            guard let shown, shown.folderID == snapshot.folderID else {
                return show(snapshot, fit: !snapshot.board.rounds.isEmpty)
            }
            let current = shown.board.revision
            if snapshot.board.revision > current {
                return show(snapshot, fit: shown.board.rounds.isEmpty && !snapshot.board.rounds.isEmpty)
            }
            if snapshot.board.revision == current {
                return report(nil)
            }
            return report(.olderRevision(file: snapshot.folder.boardFile, shown: current, found: snapshot.board.revision))
        }
    }

    private mutating func show(_ snapshot: BoardSnapshot, fit: Bool) -> Update {
        shown = snapshot
        problem = nil
        return .board(fit: fit)
    }

    private mutating func report(_ newProblem: TackError?) -> Update {
        guard newProblem != problem else { return .unchanged }
        problem = newProblem
        return .problemChanged
    }
}

/// The lines of a window's problem strip, each `code: message`: the board's problem first, then each
/// reason the window cannot draw marks, the marks it refuses first, then each image that failed. At
/// most `shown` lines, and one more counting the rest. With at most one board problem, a mark's line
/// is among the first two.
public func problemLines(board: TackError?, marks: [TackError], images: [TackError], shown: Int) -> [String] {
    let problems = (board.map { [$0] } ?? []) + marks + images
    var lines = problems.prefix(shown).map { "\($0.code): \($0.message)" }
    if problems.count > shown {
        lines.append("and \(problems.count - shown) more")
    }
    return lines
}
