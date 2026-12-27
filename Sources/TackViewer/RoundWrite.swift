import Darwin
import Foundation
import TackCore

/// What came of images dropped on the window of a saved board.
public enum RoundOutcome: Equatable, Sendable {
    /// They are on the board as one round, put there as these pieces. `failure` is what failed after that; nil when nothing did.
    case added(SheetPieces, [ThumbnailWarning], failure: TackError?)
    /// The board may have been replaced by one that holds them as these pieces: only another reading tells.
    case mayHaveLanded(SheetPieces)
    /// The board was not changed.
    case refused(RoundRefusal)
}

/// Why images were not added to a saved board.
public enum RoundRefusal: Equatable, Sendable {
    /// Another folder is at the board's path than the one the window showed.
    case anotherBoard
    /// Tack is about to quit, and starts no add.
    case quitting
    case failed(TackError)
}

/// Images to add now, as one round, to the saved board of a window: to the sheet and the folder it showed when they were
/// dropped on it. The app adds them off the main thread, then gives what came of it to `AppRouting.added`.
public final class RoundWrite: Equatable, Sendable {
    let drop: Drop
    /// The folder of the board the window showed.
    let folder: FileID
    public let window: WindowID
    private let board: URL

    init(_ drop: Drop, in folder: FileID, on board: URL, in window: WindowID) {
        self.drop = drop
        self.folder = folder
        self.board = board
        self.window = window
    }

    public static func == (left: RoundWrite, right: RoundWrite) -> Bool { left === right }

    /// Adds the images, here: it blocks on the board's files, so runs off the main thread.
    public func perform() -> CompletedRound {
        CompletedRound(write: self, outcome: RoundOutcome(Result { () throws(RoundNotPut) in
            let found: BoardFolder
            do throws(TackError) {
                found = try BoardFolder.open(at: board)
            } catch {
                throw .refused(error)
            }
            return try found.addRound(drop.images, as: drop.round, to: drop.sheet, in: folder)
        }, on: board, in: folder))
    }
}

/// An add of images to a saved board and what came of it. Only `RoundWrite.perform` makes one.
public struct CompletedRound: Sendable {
    let write: RoundWrite
    let outcome: RoundOutcome

    fileprivate init(write: RoundWrite, outcome: RoundOutcome) {
        self.write = write
        self.outcome = outcome
    }
}

extension RoundOutcome {
    /// What came of an add to the board at `board`, for the folder `folder`.
    init(_ put: Result<RoundPut, RoundNotPut>, on board: URL, in folder: FileID) {
        switch put {
        case .success(let put):
            self = .added(put.pieces, put.thumbnailFailures.map { ThumbnailWarning(image: $0.image, error: $0.error) }, failure: put.failure)
        case .failure(.mayHaveLanded(let pieces, _)):
            self = .mayHaveLanded(pieces)
        case .failure(.refused(let error)):
            var info = stat()
            self = .refused(stat(board.filePath, &info) == 0 && FileID(info) != folder ? .anotherBoard : .failed(error))
        }
    }

    /// What the window says of it.
    var news: WindowNews {
        switch self {
        case .added(_, let warnings, failure: nil): .added(warnings)
        case .added(_, _, failure: let failure?): .notAdded(.tack(failure), .committed)
        case .mayHaveLanded: .mayHavePut
        case .refused(let refusal): .notPut(refusal)
        }
    }
}
