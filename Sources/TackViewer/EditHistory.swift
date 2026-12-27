import Foundation
import TackCore

/// Which way a step through a window's edits goes.
public enum HistoryStep: Hashable, Sendable {
    case undo, redo
}

/// The edits made by hand in a board's window to what is on its sheets, the images dropped there among them, those of every
/// sheet in the order they were made: the last one is undone first, and the one undone last is made again first. What a command writes and what is done to the
/// sheets themselves is no part of it, and leaves it as it is. It is over with another board at the path, and goes on
/// where the board is saved.
public struct EditHistory: Sendable {
    /// One edit. No two are the same.
    public struct Entry: Hashable, Sendable {
        private let id = UUID()
        fileprivate(set) var change: BoardChange
        /// What is selected on its sheet once it is undone, and once it is made again.
        let before, after: BoardSelection.Kept

        fileprivate init(_ change: BoardChange, before: BoardSelection.Kept, after: BoardSelection.Kept) {
            self.change = change
            self.before = before
            self.after = after
        }
    }

    /// The folder the edits were made in; nil while there are none, and until the window read the board its images were
    /// dropped on.
    private var folder: FileID?
    private var made: [Entry] = []
    private var undone: [Entry] = []

    public init() {}

    /// The edit `step` is for next; nil when there is none.
    public func next(_ step: HistoryStep) -> Entry? {
        switch step {
        case .undo: made.last
        case .redo: undone.last
        }
    }

    /// `change` was made on the board in `folder`, nil before the window read its board. `before` is selected once it is undone,
    /// and `after` once it is made again. What was undone before is not made again after it.
    mutating func record(_ change: BoardChange, before: BoardSelection.Kept, after: BoardSelection.Kept, in folder: FileID?) {
        self.folder = folder
        made.append(Entry(change, before: before, after: after))
        undone = []
    }

    /// `entry`, the next one for `step`, was undone or made again.
    mutating func take(_ step: HistoryStep, of entry: Entry, made mark: MarkChange? = nil) {
        guard next(step) == entry else { return }
        var moved = step == .undo ? made.removeLast() : undone.removeLast()
        if let mark { moved.change = .mark(step == .undo ? mark.reversed : mark) }
        switch step {
        case .undo: undone.append(moved)
        case .redo: made.append(moved)
        }
    }

    /// Forgets `entry`, which `step` could not be done for. The others stay.
    mutating func skip(_ step: HistoryStep, of entry: Entry) {
        switch step {
        case .undo: made.removeAll { $0 == entry }
        case .redo: undone.removeAll { $0 == entry }
        }
    }

    /// Forgets the edits of comments that are on `board` and no longer Open, and those of pictures that go with one: what was
    /// sent is neither undone nor made again.
    mutating func seal(by board: Board) {
        let sealed = Set(board.comments.items.lazy.filter { $0.state != .open }.map(\.number))
        guard !sealed.isEmpty else { return }
        func isSealed(_ entry: Entry) -> Bool {
            switch entry.change {
            case .comment(let change): sealed.contains(change.comment.item.number)
            case .taking(let pieces), .putting(let pieces): pieces.comments.contains { sealed.contains($0.item.number) }
            case .label, .moving, .columns, .mark, .picture: false
            }
        }
        made.removeAll(where: isSealed)
        undone.removeAll(where: isSealed)
    }

    /// The window shows the board in `folder` now: edits made in another one are forgotten.
    mutating func read(_ folder: FileID) {
        if let made = self.folder, made != folder { self = EditHistory() }
        self.folder = folder
    }
}
