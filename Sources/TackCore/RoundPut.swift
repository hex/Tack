import Darwin

/// A round added to a board for the window its images were dropped on: it was put there for certain.
public struct RoundPut: Sendable {
    /// The round as it was put there, with what was on either side of it.
    public let pieces: SheetPieces
    public let thumbnailFailures: [ThumbnailFailure]
    /// What failed once the board held the round, such as a flush; nil when nothing did.
    public let failure: TackError?
}

/// Why a round was not added to a board, or is not known to be.
public enum RoundNotPut: Error, Equatable, Sendable {
    /// The board was not changed.
    case refused(TackError)
    /// The disk failed once board.json was replaced, and the board, read again, does not hold these pieces as they were put
    /// there: they may be gone again, or changed since.
    case mayHaveLanded(SheetPieces, TackError)
}

extension BoardFolder {
    /// Adds `imports`, one row in that order, as the round `id` at the end of the sheet `sheet` of the board in the folder
    /// `shown`, as `addRound(_:columns:to:)` adds them. Another folder at the board's path, when the add starts or once it has
    /// the board's writer lock, refuses it with board-not-found: neither folder gets the round, nor keeps an image stored for
    /// it. A board that has a round of that id already, on any sheet, refuses it with pictures-changed.
    ///
    /// When the disk fails once board.json was replaced, board.json is read again under the lock: the round counts as added
    /// when it is there as it was put, with nothing on it, and as refused when the board is at an earlier revision.
    public func addRound(
        _ imports: [ImportRequest], as id: RoundID, to sheet: SheetID, in shown: FileID
    ) throws(RoundNotPut) -> RoundPut {
        guard let columns = ColumnCount(imports.count) else { throw .refused(.nothingToAdd) }
        return try putRound(id, to: sheet, in: shown) { root, check, onAppend throws(TackError) in
            try addRound(
                imports, columns: columns, id: id, to: .sheet(.id(sheet)), in: root, recording: nil, checking: check, onAppend: onAppend
            ).thumbnailFailures
        }
    }

    /// Has `add` add the round `id` to the sheet `sheet` of the board in the folder `shown`, as `addRound(_:as:to:in:)` says:
    /// it is given that folder, open, and the check and the look at the board to pass on to
    /// `addRound(_:columns:id:to:in:recording:checking:onAppend:)`.
    func putRound(
        _ id: RoundID, to sheet: SheetID, in shown: FileID,
        by add: (Int32, (Board) throws(TackError) -> Void, (Board) -> Void) throws(TackError) -> [ThumbnailFailure]
    ) throws(RoundNotPut) -> RoundPut {
        let root = Darwin.open(path, O_SEARCH | O_CLOEXEC)
        guard root >= 0 else {
            throw .refused(errno == ENOENT ? .boardNotFound(path: path) : .io(operation: "open", path: path, errno: errno))
        }
        defer { close(root) }
        var attempted: Board?
        do throws(TackError) {
            guard try FileID(of: root, path: path) == shown else { throw .boardNotFound(path: path) }
            let failures = try add(root, { board throws(TackError) in
                try shown.confirmBoard(at: path)
                guard board.round(id) == nil else {
                    throw .picturesChanged(place: board.place(of: try board.sheet(.id(sheet), at: path), at: path))
                }
            }, { attempted = $0 })
            guard let pieces = attempted.flatMap({ SheetPieces(round: id, on: $0) }) else {
                preconditionFailure("the board \(path) lacks the round \(id) just added")
            }
            return RoundPut(pieces: pieces, thumbnailFailures: failures, failure: nil)
        } catch {
            // The folder is flushed only once the board in it was replaced.
            guard case .io(operation: "flush", _, _) = error, let attempted, let pieces = SheetPieces(round: id, on: attempted)
            else { throw .refused(error) }
            let found = try? withExclusiveLock(on: root) { () throws(TackError) in
                try BoardFile.parse(readManifest(in: root).bytes, file: boardFile)
            }
            guard let found else { throw .mayHaveLanded(pieces, error) }
            if BoardChange.putting(pieces).isMade(on: found) { return RoundPut(pieces: pieces, thumbnailFailures: [], failure: error) }
            throw found.revision < attempted.revision ? .refused(error) : .mayHaveLanded(pieces, error)
        }
    }
}
