import Darwin
import Foundation
import TackCore

/// An edit made by hand in a board's window to what is on its sheets. It is for the folder the window shows: another board
/// put at the board's path is left as it is.
public struct BoardEdit: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// A label was typed.
        case label(LabelChange)
        /// The pieces were deleted, `isConfirmed` when a question was answered for that, with `selected` selected.
        case deletion(SheetPieces, isConfirmed: Bool, selected: BoardSelection.Kept)
        /// Pictures or a round were moved, with `selected` selected.
        case move(SheetMove, selected: BoardSelection.Kept)
        /// A round got other columns, on this sheet as the person saw it, with `selected` selected.
        case repack(ColumnsChange, on: BoardSheet, selected: BoardSelection.Kept)
        /// A comment was typed for a picture, typed again, or removed.
        case comment(OpenCommentChange)
        /// One gesture changes the positions or transforms of its pictures together.
        case picture(PictureChange, before: BoardSelection.Kept, after: BoardSelection.Kept)
        case mark(MarkChange, before: BoardSelection.Kept, after: BoardSelection.Kept)
        /// An edit made before is taken back, or made again.
        case step(HistoryStep, EditHistory.Entry)
    }

    let kind: Kind
    let folder: FileID
    /// The change under the lock. The step in kind keeps the entry requested, also for Skip.
    private(set) var madeMark: MarkChange?
    /// The fields the gesture changed, without its snap targets or other surroundings.
    private(set) var madePicture: PictureChange?

    init(kind: Kind, folder: FileID) {
        self.kind = kind
        self.folder = folder
    }

    /// What of the board changes.
    public var change: BoardChange {
        if let madeMark { return .mark(madeMark) }
        return switch kind {
        case .label(let change): .label(change)
        case .deletion(let pieces, _, _): .taking(pieces)
        case .move(let move, _): .moving(move.change)
        case .repack(let change, _, _): .columns(change)
        case .comment(let change): .comment(change)
        case .picture(let request, _, _): .picture(madePicture ?? request)
        case .mark(let change, _, _): .mark(change)
        case .step(.undo, let entry): entry.change.reversed
        case .step(.redo, let entry): entry.change
        }
    }

    /// What is selected on its sheet once it took back an edit made before, or made it again; nil for any other edit.
    public var selects: BoardSelection.Kept? {
        switch kind {
        case .label, .deletion, .move, .repack, .picture, .mark, .comment: nil
        case .step(.undo, let entry): entry.before
        case .step(.redo, let entry): entry.after
        }
    }

    /// The mark it put on the board or changed there, to be selected; nil when it did neither.
    public var writtenMark: BoardSelection.Kept? {
        guard let madeMark, let mark = madeMark.to else { return nil }
        return BoardSelection.Kept(mark: mark.id, on: madeMark.sheet, in: folder)
    }

    /// Whether what was typed for a comment is written.
    var isOfTypedComment: Bool {
        switch kind {
        case .comment(.putting), .comment(.changing): true
        case .label, .deletion, .move, .repack, .picture, .mark, .comment(.taking), .step: false
        }
    }

    /// Makes the edit on the board at `board`, here: it blocks on the board's files, so runs off the main thread. `onMaking` is
    /// given a deletion with what is on either side of its pieces as they go, which tells where they are put back, a move with
    /// that of both places, a comment under its assigned number, a picture with its changed fields, or a mark with its
    /// actual neighbours and extent.
    func perform(on board: URL, onMaking: (BoardEdit) -> Void = { _ in }) -> Result<WrittenBoard, EditRefusal> {
        Result { () throws(TackError) in
            let found = try BoardFolder.open(at: board)
            let written = switch kind {
            case .comment(.putting(let comment)):
                try found.addComment(
                    comment.item.text, on: comment.item.panel, seen: comment.target, at: comment.item.at,
                    drawings: comment.item.drawings, in: folder
                ) {
                    onMaking(BoardEdit(kind: .comment(.putting($0)), folder: folder))
                }.board
            case .label, .repack, .comment: try found.make(change, in: folder)
            case .picture, .mark, .step:
                try performChange(in: found, onMaking: onMaking)
            case .deletion(let pieces, let isConfirmed, let selected):
                try found.delete(pieces, isConfirmed: isConfirmed, in: folder) {
                    onMaking(BoardEdit(kind: .deletion($0, isConfirmed: isConfirmed, selected: selected), folder: folder))
                }
            case .move(let move, let selected):
                try found.move(move, in: folder) { onMaking(BoardEdit(kind: .move($0, selected: selected), folder: folder)) }
            }
            return WrittenBoard(snapshot: BoardSnapshot(folder: found, board: written, folderID: folder))
        }.mapError { EditRefusal($0, at: board, in: folder) }
    }

    private func performChange(in board: BoardFolder, onMaking: (BoardEdit) -> Void) throws(TackError) -> Board {
        if case .picture(let request, _, _) = kind {
            return try board.make(request, in: folder) { actual in
                var made = self
                made.madePicture = actual
                onMaking(made)
            }
        }
        guard case .mark(let mark) = change else { return try board.make(change, in: folder) }
        let isHistory = if case .step = kind { true } else { false }
        return try board.makeMark(mark, in: folder, isHistory: isHistory) { actual in
            var made = self
            made.madeMark = actual
            onMaking(made)
        }
    }

    /// What the window says when the edit was refused for `refusal`.
    func news(of refusal: EditRefusal) -> WindowNews { .notEdited(self, refusal) }
}

/// The board as an edit left it.
public struct WrittenBoard: Equatable, Sendable {
    let snapshot: BoardSnapshot

    public static func == (left: WrittenBoard, right: WrittenBoard) -> Bool {
        left.snapshot.folderID == right.snapshot.folderID && left.snapshot.board == right.snapshot.board
    }
}

/// Why an edit or a Send was not made, or is not known to be.
public enum EditRefusal: Error, Equatable, Sendable {
    /// Another folder is at the board's path than the one the window shows.
    case anotherBoard
    /// Tack is about to quit, and starts none.
    case quitting
    /// Tack saves the temporary board or moves it to the Trash, or is about to ask about it, or writes one edit there while another waits.
    /// A Send waits for no other write either.
    case busy
    /// The board was replaced, and that may not last: only another reading tells whether the change is on it.
    case mayHaveLanded
    case failed(TackError)

    /// What `error` says of a write to the board in `folder`, which was at `board` as the window read it.
    init(_ error: TackError, at board: URL, in folder: FileID) {
        // The folder is flushed only once the board in it was replaced.
        if case .io(operation: "flush", _, _) = error {
            self = .mayHaveLanded
            return
        }
        var info = stat()
        self = stat(board.filePath, &info) == 0 && FileID(info) != folder ? .anotherBoard : .failed(error)
    }

    /// Whether the board is no longer as the edit found it.
    var isConflict: Bool {
        switch self {
        case .anotherBoard: true
        case .failed(.sheetIDNotFound), .failed(.panelNotFound), .failed(.roundNotFound), .failed(.labelChanged): true
        case .failed(.markOutOfBounds), .failed(.noteOutOfBounds), .failed(.markOnEmptyBoard), .failed(.markPanelNotFound): true
        case .failed(.editConflict), .failed(.picturesChanged), .failed(.orderChanged), .failed(.sheetRenamed), .failed(.imageAltered): true
        case .failed(.comments(.changed, _)), .failed(.comments(.missingPicture, _)), .failed(.openComments): true
        case .quitting, .busy, .mayHaveLanded, .failed: false
        }
    }
}

/// An edit of the board of a window, to make now. The app makes it off the main thread, then gives what came of it to
/// `AppRouting.edited`.
public final class EditWrite: Equatable, Sendable {
    let edit: BoardEdit
    public let window: WindowID
    private let board: URL

    init(_ edit: BoardEdit, on board: URL, in window: WindowID) {
        self.edit = edit
        self.board = board
        self.window = window
    }

    public static func == (left: EditWrite, right: EditWrite) -> Bool { left === right }

    /// Makes the edit, here, as `BoardEdit.perform` does.
    public func perform() -> CompletedEdit {
        var made = edit
        let outcome = edit.perform(on: board) { made = $0 }
        return CompletedEdit(write: self, edit: made, outcome: outcome)
    }
}

/// An edit of a board and what came of it. Only `EditWrite.perform` makes one.
public struct CompletedEdit: Sendable {
    let write: EditWrite
    /// The edit as it was made.
    let edit: BoardEdit
    let outcome: Result<WrittenBoard, EditRefusal>

    fileprivate init(write: EditWrite, edit: BoardEdit, outcome: Result<WrittenBoard, EditRefusal>) {
        self.write = write
        self.edit = edit
        self.outcome = outcome
    }
}
