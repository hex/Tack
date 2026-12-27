import Darwin
import Foundation
import TackCore

/// One press of the plus beside the tabs. No two are the same.
struct PlusPress: Hashable, Sendable {
    private let value = UUID()
}

/// A change to a board's sheets made by hand in its window. It is for the folder the window shows: another board put at
/// the board's path, whose first sheet can have the same id and name, is left as it is.
public struct SheetChange: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// Make a sheet of the next free name, as this press of the plus asks.
        case make(PlusPress)
        case rename(SheetID, from: SheetName, to: SheetName)
    }

    let kind: Kind
    let folder: FileID

    /// Makes the change on the board at `board`, here: it blocks on the board's files, so runs off the main thread.
    func perform(on board: URL) -> Result<WrittenSheet, SheetRefusal> {
        Result { () throws(TackError) in
            let found = try BoardFolder.open(at: board)
            let written = switch kind {
            case .make: try found.createSheet(in: folder)
            case .rename(let sheet, let from, let to): try found.renameSheet(sheet, from: from, to: to, in: folder)
            }
            return WrittenSheet(id: written.sheet.id, name: written.sheet.name, revision: written.board.revision, folder: folder)
        }.mapError { error in
            var info = stat()
            return stat(board.filePath, &info) == 0 && FileID(info) != folder ? .anotherBoard : .failed(error)
        }
    }

    /// What the window says when the change was refused for `refusal`.
    func news(of refusal: SheetRefusal) -> WindowNews {
        switch kind {
        case .make: .sheetNotMade(refusal)
        case .rename(_, let from, let to): .notRenamed(from, to: to.rawValue, refusal)
        }
    }
}

/// A sheet as a change left it on the board in this folder, at the revision the board had then.
public struct WrittenSheet: Equatable, Sendable {
    let id: SheetID
    let name: SheetName
    let revision: Revision
    let folder: FileID
}

/// Why a change to a board's sheets was not made.
public enum SheetRefusal: Error, Equatable, Sendable {
    /// Another folder is at the board's path than the one the window shows.
    case anotherBoard
    /// Tack is about to quit, and starts no change.
    case quitting
    case failed(TackError)
}

/// A change to the sheets of the board of a window, to make now. The app makes it off the main thread, then gives what
/// came of it to `AppRouting.changed`.
public final class SheetWrite: Equatable, Sendable {
    let change: SheetChange
    public let window: WindowID
    private let board: URL

    init(_ change: SheetChange, on board: URL, in window: WindowID) {
        self.change = change
        self.board = board
        self.window = window
    }

    public static func == (left: SheetWrite, right: SheetWrite) -> Bool { left === right }

    /// Makes the change, here, as `SheetChange.perform` does.
    public func perform() -> CompletedSheetWrite {
        CompletedSheetWrite(write: self, outcome: change.perform(on: board))
    }
}

/// A change to a board's sheets and what came of it. Only `SheetWrite.perform` makes one.
public struct CompletedSheetWrite: Sendable {
    let write: SheetWrite
    let outcome: Result<WrittenSheet, SheetRefusal>

    fileprivate init(write: SheetWrite, outcome: Result<WrittenSheet, SheetRefusal>) {
        self.write = write
        self.outcome = outcome
    }
}
