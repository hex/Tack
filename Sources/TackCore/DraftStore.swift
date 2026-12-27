import Darwin
import Foundation

/// A temporary board's id: a lowercase UUID, which names the draft's folder in the draft store.
public struct DraftID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        guard rawValue == rawValue.lowercased(), UUID(uuidString: rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    static func generate() -> DraftID {
        // A UUID prints as 36 uppercase hex digits and hyphens, which lowercased is a valid id.
        DraftID(rawValue: UUID().uuidString.lowercased())!
    }

    public var description: String { rawValue }
}

/// Why a draft operation stopped.
public enum DraftStoreError: Error, Equatable, Sendable {
    /// A board, image or file operation failed, as `tack` reports it.
    case tack(TackError)
    /// Another process holds the lease of the draft whose folder is `draft`.
    case inUse(draft: String)
    /// The board would land at `destination`, in the folder `container`: a board's folder, which may
    /// be the one being saved, or the draft store.
    case destinationInside(destination: String, container: String)
    /// The folder opened at `path` is a different folder from the one chosen for the board.
    case destinationFolderChanged(path: String)
    /// Save As refused to copy the board: `path` names the entry and `problem` says why.
    case copyRefused(path: String, CopyProblem)
    /// Saving the draft's board at `board` to `destination` would cross to another volume, which a
    /// save, a move, cannot do; Save As copies instead.
    case otherVolume(board: String, destination: String)
    /// The folder at `folder` is not a draft this process can use, for the reason `problem` gives.
    case notADraft(folder: String, DraftProblem)
    /// A drop was not added again: this is what came of the last drop the draft's record names, which is
    /// another drop or one whose round may have been removed.
    case notAddedAgain(LastDrop)
    /// `error` stopped an operation on the draft whose folder is `folder`, which then left that
    /// folder, or some of it, in place, for the reason `leftover` gives.
    indirect case leftBehind(DraftStoreError, folder: String, Leftover)
}

/// An entry of the draft store whose name is a draft's id, as recovery finds it.
public struct FoundDraft: Equatable, Sendable {
    /// The entry's name in the store, the draft's id.
    public let name: String
    public let state: FoundState
}

/// What recovery finds a draft holds, or why it is not one it can use.
public enum FoundState: Equatable, Sendable {
    /// A board something was added to, now at `revision`: the draft can be reopened, also with every round
    /// removed since. `lastDrop` says whether the last drop begun on it committed; nil when the record names
    /// none.
    case recoverable(revision: Revision, lastDrop: LastDrop?)
    /// A first drop that never committed: no record yet, as `isStoppedFirstDrop` tells it, no board, or
    /// a board at revision 0.
    case nothingAdded
    /// A save that finished: the board is at `board`, and the draft's folder is gone, unless
    /// `folderLeft` says why it stays.
    case saved(board: String, folderLeft: Leftover?)
    /// Another process holds the draft's lease.
    case inUse
    /// The entry is not a draft recovery can settle, for the reason given.
    case problem(DraftProblem)
}

/// Whether the last drop begun on a draft committed, told by its round's id, which the drop chose
/// before its images were imported, and by the revision the board was at then.
public enum LastDrop: Equatable, Sendable {
    /// The round is on the board, on any of its sheets, whichever of its pictures are left on it.
    case committed(RoundID)
    /// The round is not on the board, which is still at the revision the drop began on, so the drop never
    /// committed: adding it again with that round id adds it once.
    case notCommitted(RoundID)
    /// The round is not on the board, which changed since the drop began: the drop never committed, or its
    /// round was removed since. It is not to be added again.
    case mayHaveBeenRemoved(RoundID)
}

/// Why a folder in the draft store is not a draft an operation can use.
public enum DraftProblem: Equatable, Sendable {
    /// A link or a file has the draft folder's name.
    case notAFolder
    /// The folder holds no record, draft.json.
    case recordMissing
    /// draft.json is a link, a folder or another kind of entry, not a file.
    case recordNotAFile
    /// The record says a save to `destination` is under way: recovery settles it before the draft
    /// can change.
    case saveUnfinished(destination: String)
    /// The record says a save to `destination` was under way, but the board is neither in the draft's
    /// folder nor at the destination as the folder the record names: nothing is changed.
    case saveUnresolved(destination: String)
    /// The draft's board.json cannot be read: the error says why.
    case boardUnreadable(TackError)
    /// The draft's folder or record cannot be read, or its record written: the error says why.
    case unreadable(TackError)
    /// The record cannot be read as this draft's: the text says why.
    case recordInvalid(String)
    /// The draft's path leads to another folder than the one this process holds.
    case folderReplaced
    /// The draft's folder holds no Untitled.tack.
    case boardMissing
    /// Untitled.tack in the draft's folder is a link or a file, not a board's folder.
    case boardNotAFolder
    /// Untitled.tack in the draft's folder is another folder than the one the draft's record names.
    case boardReplaced
    /// The draft's first drop stopped before its record named a board of the draft's.
    case boardNotMade
    /// The draft's board.json is at `revision`, below `base`, the revision the draft's last drop began
    /// on: board.json was replaced by an older one, so whether the drop committed cannot be told.
    case boardRolledBack(revision: Revision, base: Revision)
    /// The draft's folder holds entries the draft did not make, by name.
    case holdsMore([String])
}

/// Why an operation that failed left a draft's folder, or some of it, in place.
public enum Leftover: Equatable, Sendable {
    /// The draft's board holds a committed round, its own or another writer's, at `revision`: the
    /// draft is kept for recovery.
    case roundCommitted(revision: Revision)
    /// The draft's board.json cannot be read, so whether it holds a round is not known: the draft is
    /// kept for recovery.
    case boardUnreadable(TackError)
    /// The draft's path leads to another folder than the one this process holds: nothing is removed.
    case folderReplaced
    /// Another process holds the folder's lease: the folder is left to it.
    case heldElsewhere
    /// The board moved, but its new folder could not be flushed, so the move may not survive a power
    /// loss: the draft's record stays, naming the save, for recovery to settle.
    case flushFailed(TackError)
    /// A save refused before its rename could not set the draft's record back from moving: the error
    /// says why. The board is still the draft's.
    indirect case recordLeftMoving(DraftStoreError)
    /// The draft's folder holds these entries, which the draft did not make: they and its record stay.
    case unknownEntries([String])
    /// Removing it failed: the error names the entry and why.
    case removalFailed(TackError)
    /// The board is not at the destination as the save left it, so the record stays for recovery.
    case boardNotAtDestination
}

/// What adding one round to a draft gave: the board as written, the round, and each thumbnail file
/// not written, with its error. A thumbnail file not written does not undo the round.
public struct RoundAdded: Sendable {
    public let board: Board
    public let round: Round
    /// Whether the round was on the board already, where the drop had put it before: nothing was written then.
    public let wasThere: Bool
    public let thumbnailFailures: [ThumbnailFailure]
}

/// A draft's board moved to its destination by a save.
public struct DraftSaved: Sendable, Equatable {
    /// The board's path now.
    public let board: URL
    /// Why the draft's folder, or its record, could not be removed once the board had moved: the save
    /// stands, and recovery lists the folder as saved at `board` while its record says so.
    public let folderLeft: Leftover?
}

/// The folder that holds temporary boards, each in a private folder of its own named by its id,
/// beside nothing but the draft's record: `<root>/<id>/Untitled.tack` and `<root>/<id>/draft.json`.
/// board.json holds nothing about the draft. The store creates the root, private, when missing, and
/// reads and removes nothing in it but draft folders.
public struct DraftStore: Sendable {
    /// The board's name in its draft folder.
    public static let boardName = "Untitled.tack"
    /// The record's name in its draft folder.
    static let recordName = "draft.json"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The folder of the draft `id`.
    func folder(of id: DraftID) -> URL {
        root.appending(path: id.rawValue, directoryHint: .isDirectory)
    }

    /// Makes a draft whose board holds `imports` as its first round: one row, a panel per import in
    /// the order given. The draft's lease is taken before its record or board exists, and its record
    /// is written before its board, so a draft whose first round never committed is one whose board
    /// is missing or at revision 0. A refused import removes the draft's folder and reports the
    /// import's error; when the folder cannot be removed, the error says what was left and why.
    public func createDraft(_ imports: [ImportRequest]) throws(DraftStoreError) -> (draft: Draft, added: RoundAdded) {
        guard !imports.isEmpty else { throw .tack(.nothingToAdd) }
        let draft = try reserveDraft()
        let board: CreatedBoard
        do throws(DraftStoreError) {
            board = try draft.createBoard()
        } catch {
            throw draft.discard(after: error, createdBoard: nil)
        }
        do throws(DraftStoreError) {
            return (draft, try draft.addFirstRound(imports, to: board))
        } catch {
            throw draft.discard(after: error, createdBoard: board)
        }
    }

    /// Each entry of the store named as a draft's id, sorted by name, with what it holds. Other
    /// entries are left out. Each draft is looked at under its lease, so one another process holds
    /// is listed as in use; a save its record says is under way is settled first, as `Draft.settle`
    /// says. Nothing else is changed.
    public func recoverableDrafts() throws(DraftStoreError) -> [FoundDraft] {
        let rootPath = root.filePath
        let folder = open(rootPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else {
            if errno == ENOENT { return [] }
            throw .tack(.io(operation: "open", path: rootPath, errno: errno))
        }
        defer { close(folder) }
        let names = try tack { () throws(TackError) in try entries(of: folder, path: rootPath) }
        return names.compactMap { DraftID(rawValue: $0) }
            .map { FoundDraft(name: $0.rawValue, state: find($0)) }
            .sorted { $0.name < $1.name }
    }

    /// What the draft `id` holds, looked at under its lease.
    private func find(_ id: DraftID) -> FoundState {
        do throws(DraftStoreError) {
            return try Draft(id: id, store: self, lease: try Self.takeLease(of: folder(of: id))).settle()
        } catch {
            switch error {
            case .inUse: return .inUse
            case .notADraft(_, let problem): return .problem(problem)
            case .tack(let failure): return .problem(.unreadable(failure))
            case .otherVolume, .destinationInside, .destinationFolderChanged, .leftBehind, .copyRefused, .notAddedAgain:
                preconditionFailure("finding a draft only reads it and writes its record: \(error)")
            }
        }
    }

    /// Takes the lease of the draft `id` for this process, to reopen it, add to it, save it or move it
    /// to the Trash. Refused with in-use while another process holds it, and as not a draft when its
    /// folder is a link or a file, or holds no record that names it. A folder that holds no more than a
    /// first drop stopped before its record was in place left, as `isStoppedFirstDrop` tells it, opens
    /// for the Trash only: the draft has no record to add to, save or copy by.
    public func openDraft(_ id: DraftID) throws(DraftStoreError) -> Draft {
        let folder = folder(of: id)
        let lease = try Self.takeLease(of: folder)
        let trashOnly: Bool
        do throws(TackError) {
            trashOnly = try isStoppedFirstDrop(lease, path: folder.filePath, id: id)
        } catch {
            Draft.release(lease)
            throw .tack(error)
        }
        let draft = Draft(id: id, store: self, lease: lease, trashOnly: trashOnly)
        if !trashOnly, case .moving(_, _, let destination) = try draft.readRecord().state {
            throw .notADraft(folder: draft.folder.filePath, .saveUnfinished(destination: destination))
        }
        return draft
    }

    /// Creates a new draft's private folder, takes its lease and writes its record.
    func reserveDraft() throws(DraftStoreError) -> Draft {
        let draft = try holdNewFolder(try makeDraftFolder())
        try draft.writeFirstRecordOrDiscard()
        return draft
    }

    /// Creates the store's root when missing, then a new draft's folder in it, private; gives the
    /// draft's id.
    func makeDraftFolder() throws(DraftStoreError) -> DraftID {
        try tack { () throws(TackError) in try createFolders(root) }
        let id = DraftID.generate()
        let path = folder(of: id).filePath
        guard mkdir(path, 0o700) == 0 else { throw .tack(.io(operation: "create", path: path, errno: errno)) }
        return id
    }

    /// Takes the lease of the folder `makeDraftFolder` just made for the draft `id`. When another
    /// process holds it, leaves the folder to that process; when the lease cannot be taken for another
    /// reason, removes the folder if it is still empty, and otherwise reports it as left, with why.
    func holdNewFolder(_ id: DraftID) throws(DraftStoreError) -> Draft {
        let folder = folder(of: id)
        do throws(DraftStoreError) {
            return Draft(id: id, store: self, lease: try Self.takeLease(of: folder))
        } catch {
            if case .inUse = error { throw .leftBehind(error, folder: folder.filePath, .heldElsewhere) }
            guard rmdir(folder.filePath) == 0 else {
                let removal = TackError.io(operation: "remove", path: folder.filePath, errno: errno)
                throw .leftBehind(error, folder: folder.filePath, .removalFailed(removal))
            }
            throw error
        }
    }

    /// Opens the draft folder `folder`, not following a link in its place, and takes its lease: an
    /// exclusive flock on the folder, which no other open of it can take while this one holds it, and
    /// which ends when the descriptor is closed, also when the process ends.
    static func takeLease(of folder: URL) throws(DraftStoreError) -> Int32 {
        let descriptor = open(folder.filePath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            // O_NOFOLLOW with O_DIRECTORY refuses a link with ENOTDIR, or ELOOP.
            if errno == ENOTDIR || errno == ELOOP { throw .notADraft(folder: folder.filePath, .notAFolder) }
            throw .tack(.io(operation: "open", path: folder.filePath, errno: errno))
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let failure = errno
            close(descriptor)
            if failure == EWOULDBLOCK { throw .inUse(draft: folder.filePath) }
            throw .tack(.io(operation: "lock", path: folder.filePath, errno: failure))
        }
        return descriptor
    }
}

/// A draft this process holds. Its lease is held from when the draft is made or opened until the
/// value goes away, and only the holder adds to the draft, saves it or moves it to the Trash. Adds
/// and saves on one draft run one at a time, from any thread.
public final class Draft: Sendable {
    public let id: DraftID
    public let store: DraftStore
    /// The draft's folder, open, holding the lease's flock.
    let lease: Int32
    /// Whether the draft was opened as a first drop stopped before its record was in place, which only
    /// goes to the Trash.
    let trashOnly: Bool
    /// Held for the whole of an add or a save.
    private let operations = NSLock()

    init(id: DraftID, store: DraftStore, lease: Int32, trashOnly: Bool = false) {
        self.id = id
        self.store = store
        self.lease = lease
        self.trashOnly = trashOnly
    }

    deinit { Self.release(lease) }

    /// Gives up `lease`, a draft folder's lease, and closes it.
    static func release(_ lease: Int32) {
        // Unlocked before the close: a process being started in another thread shares every open
        // file until it execs, close-on-exec ones included, so a close alone can leave the lease held
        // a few milliseconds longer.
        flock(lease, LOCK_UN)
        close(lease)
    }

    /// The draft's folder, which holds its record and its board.
    public var folder: URL { store.folder(of: id) }

    /// The draft's board, Untitled.tack in its folder.
    public var boardURL: URL { folder.appending(path: DraftStore.boardName, directoryHint: .isDirectory) }

    /// Adds `imports` to the sheet `target` means of the draft's board as the round `round`, a panel per
    /// import in the order given, all in one row, as `tack add` does: a refused import leaves the board
    /// as it was. The draft's record names the round before its images are imported. A board already
    /// holding the round, on any sheet, is left as it is and the round given back, so a drop whose result
    /// was lost, added again with the same round id, is added once, as `addAgain` adds it. A failure after
    /// the images were stored leaves those images in the images folder, named by no panel, and board.json as
    /// it was, or holding the round when only the board folder's flush failed: `lastDrop` tells which.
    /// `onAppend` is given the board with the round just before it is written: when the add then fails and
    /// `lastDrop` tells that the drop committed, that is what it wrote.
    public func appendRound(
        _ imports: [ImportRequest], as round: RoundID, to target: SheetTarget = .only, onAppend: (Board) -> Void = { _ in }
    ) throws(DraftStoreError) -> RoundAdded {
        operations.lock()
        defer { operations.unlock() }
        if try holding(readRecord()).drop.round == round {
            return try addRecorded(imports, as: round, to: target, onAppend: onAppend)
        }
        let board = try beginDrop(round)
        defer { close(board) }
        return try add(imports, as: round, to: target, in: board, recording: nil, onAppend: onAppend)
    }

    /// Adds the drop whose round is `round` again, as `appendRound` adds it, only while the draft's record names
    /// it as the last drop begun. A round of it on the board, on any sheet and whatever became of it since, is
    /// given back as it is. One that is not there is added only to the board as it was when the drop began:
    /// refused with `notAddedAgain` when the board changed since, for the round may have been removed, and
    /// when the record names another drop. All of that is told from the record and the board as they are
    /// under the board's writer lock, once the images are stored; a refused drop leaves none of them.
    /// `onAppend` is as `appendRound` takes it.
    public func addAgain(
        _ imports: [ImportRequest], as round: RoundID, to target: SheetTarget, onAppend: (Board) -> Void = { _ in }
    ) throws(DraftStoreError) -> RoundAdded {
        operations.lock()
        defer { operations.unlock() }
        return try addRecorded(imports, as: round, to: target, onAppend: onAppend)
    }

    /// Adds again as `addAgain` says, for a caller that holds the operations lock.
    private func addRecorded(
        _ imports: [ImportRequest], as round: RoundID, to target: SheetTarget, onAppend: (Board) -> Void
    ) throws(DraftStoreError) -> RoundAdded {
        let (inode, _) = try holding(readRecord())
        try checkBoard(inode)
        let board = try openBoard(inode)
        defer { close(board) }
        var refusal: DraftStoreError?
        do throws(DraftStoreError) {
            return try add(imports, as: round, to: target, in: board, recording: nil, checking: { current throws(TackError) in
                do throws(DraftStoreError) {
                    try checkAddAgain(round, to: inode, on: current)
                } catch {
                    refusal = error
                    throw .io(operation: "add", path: boardURL.filePath, errno: ECANCELED)
                }
            }, onAppend: onAppend)
        } catch {
            // An image of a refused drop that could not be removed is named, not the refusal.
            if case .tack(.temporaryNotRemoved) = error { throw error }
            throw refusal ?? error
        }
    }

    /// Refuses the drop `round` made again on `board`, the board in the folder of inode `inode` as read now,
    /// unless the record still names that folder and that drop, and the drop committed or never did.
    private func checkAddAgain(_ round: RoundID, to inode: UInt64, on board: Board) throws(DraftStoreError) {
        let (named, drop) = try holding(readRecord())
        try checkBoard(inode)
        guard named == inode else { throw .notADraft(folder: folder.filePath, .boardReplaced) }
        let last = try outcome(of: drop, on: board)
        switch last {
        case .committed(round), .notCommitted(round): return
        case .committed, .notCommitted, .mayHaveBeenRemoved: throw .notAddedAgain(last)
        }
    }

    /// Whether the last drop begun on the draft committed; nil when its record names none, as when its
    /// first drop stopped before making its board.
    public func lastDrop() throws(DraftStoreError) -> LastDrop? {
        operations.lock()
        defer { operations.unlock() }
        let record = try readRecord()
        guard case .holding(let inode, let drop) = record.state else {
            if case .moving(_, _, let destination) = record.state {
                throw .notADraft(folder: folder.filePath, .saveUnfinished(destination: destination))
            }
            return nil
        }
        try checkBoard(inode)
        let board = try openBoard(inode)
        defer { close(board) }
        return try outcome(of: drop, on: readBoard(board))
    }

    /// Opens the board the draft's record names, as `openBoard` does, and records `round` as the
    /// draft's last drop, begun on the board's revision now, unless the record names it already; gives
    /// the board's descriptor, which the caller closes. Refused while a save is under way, and when the
    /// board is older than the revision the last drop began on.
    func beginDrop(_ round: RoundID) throws(DraftStoreError) -> Int32 {
        let record = try readRecord()
        let (inode, drop) = try holding(record)
        try checkBoard(inode)
        let board = try openBoard(inode)
        do throws(DraftStoreError) {
            let current = try readBoard(board)
            _ = try outcome(of: drop, on: current)
            if drop.round != round {
                let next = DraftRecord.Drop(round: round, base: current.revision)
                try writeRecord(DraftRecord(id: id, created: record.created, state: .holding(board: inode, drop: next)))
            }
            return board
        } catch {
            close(board)
            throw error
        }
    }

    /// What came of `drop`, told by `board`: it committed when a round of its id is on any of the sheets. One
    /// that is not there never committed while the board is at the revision the drop began on, and may have
    /// been removed once it is past that. Refused when the board is at a revision below it.
    func outcome(of drop: DraftRecord.Drop, on board: Board) throws(DraftStoreError) -> LastDrop {
        guard board.revision >= drop.base else {
            throw .notADraft(folder: folder.filePath, .boardRolledBack(revision: board.revision, base: drop.base))
        }
        guard board.round(drop.round) == nil else { return .committed(drop.round) }
        return board.revision == drop.base ? .notCommitted(drop.round) : .mayHaveBeenRemoved(drop.round)
    }

    /// The board as the board.json of the board folder `board` is open on holds it now, as
    /// `readHeldBoard` reads it.
    func readBoard(_ board: Int32) throws(DraftStoreError) -> Board {
        try tack { () throws(TackError) in try readHeldBoard(board) }
    }

    /// The board as the board.json of the board folder `board` is open on holds it now, read through
    /// `board` only once board.json is a regular file, not a link, as `readRegularFile` reads it, and
    /// the folder holds an images folder, not a link: refused as not a board otherwise.
    private func readHeldBoard(_ board: Int32) throws(TackError) -> Board {
        let boardFile = boardURL.appending(path: "board.json").filePath
        guard case .contents(let data, _) = try readRegularFile("board.json", in: board, path: boardFile) else {
            throw .notABoard(path: boardURL.filePath, missing: "board.json")
        }
        var info = stat()
        guard fstatat(board, "images", &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { throw .notABoard(path: boardURL.filePath, missing: "images folder") }
            throw .io(operation: "stat", path: boardURL.appending(path: "images").filePath, errno: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { throw .notABoard(path: boardURL.filePath, missing: "images folder") }
        return try BoardFile.parse(data, file: boardFile)
    }

    /// Opens the draft's board, Untitled.tack in its folder, not following a link in its place; gives
    /// its descriptor, which the caller closes.
    func openBoardFolder() throws(DraftStoreError) -> Int32 {
        let descriptor = openat(lease, DraftStore.boardName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT: throw .notADraft(folder: folder.filePath, .boardMissing)
            case ENOTDIR, ELOOP: throw .notADraft(folder: folder.filePath, .boardNotAFolder)
            case let failure: throw .tack(.io(operation: "open", path: boardURL.filePath, errno: failure))
            }
        }
        return descriptor
    }

    /// Opens the draft's board as `openBoardFolder` does and checks that it is the folder of inode
    /// `inode`; gives its descriptor, which the caller closes.
    func openBoard(_ inode: UInt64) throws(DraftStoreError) -> Int32 {
        let descriptor = try openBoardFolder()
        var info = stat()
        guard fstat(descriptor, &info) == 0, UInt64(info.st_ino) == inode else {
            close(descriptor)
            throw .notADraft(folder: folder.filePath, .boardReplaced)
        }
        return descriptor
    }

    /// Records the board `board`, the one the draft's first drop created, as the draft's, then adds
    /// `imports` to it as the draft's first round.
    func addFirstRound(_ imports: [ImportRequest], to board: CreatedBoard) throws(DraftStoreError) -> RoundAdded {
        guard fsync(lease) == 0 else { throw .tack(.io(operation: "flush", path: folder.filePath, errno: errno)) }
        let round = RoundID.generate()
        try writeRecord(DraftRecord(
            id: id, created: try readRecord().created, state: .holding(board: board.inode, drop: .init(round: round, base: Revision(0)))))
        return try add(imports, as: round, to: .id(.initial), in: board.descriptor, recording: board.published)
    }

    /// Creates the draft's board, empty, at revision 0, and gives it held open: built in a hidden folder
    /// in the draft's folder, held open from its creation, and renamed to Untitled.tack by a rename
    /// that replaces nothing, so the folder held is the folder made.
    func createBoard() throws(DraftStoreError) -> CreatedBoard {
        let staging = ".\(DraftStore.boardName).\(UUID().uuidString.lowercased()).creating"
        let stagingPath = folder.appending(path: staging).filePath
        guard mkdirat(lease, staging, 0o755) == 0 else { throw .tack(.io(operation: "create", path: stagingPath, errno: errno)) }
        let descriptor = openat(lease, staging, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let failure = errno
            unlinkat(lease, staging, AT_REMOVEDIR)
            throw .tack(.io(operation: "open", path: stagingPath, errno: failure))
        }
        var info = stat()
        var imagesInfo = stat()
        let manifest: FileID
        do throws(DraftStoreError) {
            guard fstat(descriptor, &info) == 0 else { throw .tack(.io(operation: "stat", path: stagingPath, errno: errno)) }
            guard mkdirat(descriptor, "images", 0o755) == 0 else {
                throw .tack(.io(operation: "create", path: "\(stagingPath)/images", errno: errno))
            }
            guard fstatat(descriptor, "images", &imagesInfo, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw .tack(.io(operation: "stat", path: "\(stagingPath)/images", errno: errno))
            }
            manifest = try tack { () throws(TackError) in
                try writeNewFile("board.json", in: descriptor, path: "\(stagingPath)/board.json", contents: BoardFile.encode(.empty))
            }
            guard fsync(descriptor) == 0 else { throw .tack(.io(operation: "flush", path: stagingPath, errno: errno)) }
            guard renameatx_np(lease, staging, lease, DraftStore.boardName, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { throw .tack(.boardExists(path: boardURL.filePath)) }
                throw .tack(.io(operation: "create", path: boardURL.filePath, errno: errno))
            }
        } catch {
            unlinkat(descriptor, "board.json", 0)
            unlinkat(descriptor, "images", AT_REMOVEDIR)
            unlinkat(lease, staging, AT_REMOVEDIR)
            close(descriptor)
            throw error
        }
        return CreatedBoard(descriptor: descriptor, inode: UInt64(info.st_ino), manifest: manifest, images: FileID(imagesInfo))
    }

    /// What the draft holds, once a save its record says is under way is settled: when the board is
    /// still in the draft's folder as the folder the record names, the rename never happened and the
    /// record says draft again; when it is at the destination instead, on the draft's volume, the save
    /// finished and the draft's folder is removed as a finished save removes it; otherwise nothing is
    /// changed and the save is unresolved.
    ///
    /// A draft whose record names a board holds that board, read as `readHeldBoard` reads it, and is
    /// refused when the board is gone, not a folder or another folder; a draft whose record names none
    /// yet stopped before it recorded a board, and holds nothing added unless a board is there. A draft
    /// without a record holds nothing added when it is a first drop stopped before its record was in
    /// place, as `isStoppedFirstDrop` tells it, and is refused as missing its record otherwise.
    func settle() throws(DraftStoreError) -> FoundState {
        let record: DraftRecord
        do throws(DraftStoreError) {
            record = try readRecord()
        } catch {
            if case .notADraft(_, .recordMissing) = error,
               try tack({ () throws(TackError) in try isStoppedFirstDrop(lease, path: folder.filePath, id: id) }) {
                return .nothingAdded
            }
            throw error
        }
        let recorded: (board: UInt64, drop: DraftRecord.Drop)?
        switch record.state {
        case .reserved: recorded = nil
        case .holding(let inode, let last): recorded = (inode, last)
        case .moving(let inode, let last, let destination):
            recorded = (inode, last)
            if holdsBoard(inode) {
                try writeRecord(DraftRecord(id: id, created: record.created, state: .holding(board: inode, drop: last)))
            } else if try isBoard(at: destination, inode: inode) {
                return .saved(board: destination, folderLeft: forget(move: inode, to: destination))
            } else {
                return .problem(.saveUnresolved(destination: destination))
            }
        }
        guard let recorded else {
            let board: Int32
            do throws(DraftStoreError) {
                board = try openBoardFolder()
            } catch {
                if case .notADraft(_, .boardMissing) = error { return .nothingAdded }
                throw error
            }
            defer { close(board) }
            return try found(in: board, lastDrop: nil)
        }
        let board = try openBoard(recorded.board)
        defer { close(board) }
        return try found(in: board, lastDrop: recorded.drop)
    }

    /// What the draft's board, open as `board`, holds: nothing added at revision 0, else its revision
    /// and how `lastDrop`, the last drop the record names, ended on it. A board at a revision below the one
    /// that drop began on is refused, also at revision 0.
    private func found(in board: Int32, lastDrop: DraftRecord.Drop?) throws(DraftStoreError) -> FoundState {
        let current: Board
        do throws(TackError) {
            current = try readHeldBoard(board)
        } catch {
            return .problem(.boardUnreadable(error))
        }
        let last = try lastDrop.map { (drop) throws(DraftStoreError) in try outcome(of: drop, on: current) }
        return current.revision == Revision(0) ? .nothingAdded : .recoverable(revision: current.revision, lastDrop: last)
    }

    /// Whether the draft's folder holds its board as the folder of inode `inode`, links not followed.
    private func holdsBoard(_ inode: UInt64) -> Bool {
        var info = stat()
        return fstatat(lease, DraftStore.boardName, &info, AT_SYMLINK_NOFOLLOW) == 0
            && (info.st_mode & S_IFMT) == S_IFDIR && UInt64(info.st_ino) == inode
    }

    /// Whether `destination`, a real path, is a board folder of inode `inode` on the draft's volume:
    /// a folder, not a link, whose real path is `destination`, so no link on the way led to it, holding
    /// board.json, a file, and images, a folder, neither a link.
    private func isBoard(at destination: String, inode: UInt64) throws(DraftStoreError) -> Bool {
        let descriptor = open(destination, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw .tack(.io(operation: "stat", path: destination, errno: errno)) }
        guard UInt64(info.st_ino) == inode, try realPath(of: descriptor, path: destination) == destination,
              try volume(of: descriptor, path: destination) == volume(of: lease, path: folder.filePath)
        else { return false }
        return hasEntry("board.json", in: descriptor, ofType: S_IFREG) && hasEntry("images", in: descriptor, ofType: S_IFDIR)
    }

    /// Runs `moveToTrash` on the draft's folder, for the app to move it to the Trash, while this
    /// process holds the draft's lease and no add or save of it runs: only once the draft's path leads
    /// to the folder held, its record is this draft's, with no save under way, and the folder holds
    /// nothing but its record, the board the record names, still that folder, and remnants of the
    /// draft's own interrupted writes, as `checkRemnant` tells them, set against the record as it reads
    /// now. Any other entry refuses the whole folder, and the refusal
    /// names each such entry; an entry that cannot be inspected fails the call with its path and the
    /// system error. Bytes that match a remnant's go with the folder whoever wrote them, and an entry
    /// added or changed after the inventory goes unseen. A draft opened for the Trash only goes while
    /// its path leads to the folder held and the folder still holds no more than a first drop stopped
    /// before its record was in place left, as `entriesBeyondStoppedFirstDrop` tells it: the refusal
    /// names every other entry, a record included. Gives back what `moveToTrash` gives, its own
    /// outcome; it is called once, on the whole folder.
    public func withFolderToTrash<T>(_ moveToTrash: (URL) -> T) throws(DraftStoreError) -> T {
        operations.lock()
        defer { operations.unlock() }
        guard leadsToHeldFolder() else { throw .notADraft(folder: folder.filePath, .folderReplaced) }
        if trashOnly {
            let more = try tack { () throws(TackError) in try entriesBeyondStoppedFirstDrop(in: lease, path: folder.filePath, id: id) }
            guard more.isEmpty else { throw .notADraft(folder: folder.filePath, .holdsMore(more)) }
            return moveToTrash(folder)
        }
        let recordsBoard: Bool
        let current = try readRecord()
        switch current.state {
        case .moving(_, _, let destination): throw .notADraft(folder: folder.filePath, .saveUnfinished(destination: destination))
        case .reserved: recordsBoard = false
        case .holding(let board, _):
            recordsBoard = true
            // A board gone from the folder leaves less to trash, not more.
            do throws(DraftStoreError) {
                try checkBoard(board)
            } catch {
                guard case .notADraft(_, .boardMissing) = error else { throw error }
            }
        }
        let names = try tack { () throws(TackError) in try entries(of: lease, path: folder.filePath) }
        var more: [String] = []
        for name in names where !(name == DraftStore.recordName || (name == DraftStore.boardName && recordsBoard)) {
            if try tack({ () throws(TackError) in try checkRemnant(name, of: current) }) == .foreign { more.append(name) }
        }
        guard more.isEmpty else { throw .notADraft(folder: folder.filePath, .holdsMore(more.sorted())) }
        return moveToTrash(folder)
    }

    /// What the entry `name` of the draft's folder, beside its record and its board, is, set against
    /// `current`, the record as it reads now: a remnant of the draft's own stopped writes when it is
    /// named as `placeRecord` names a record temporary and holds what `checkRecordRemnant` takes, or
    /// is named as `createBoard` names a board creation folder and holds what `checkCreationRemnant`
    /// takes; foreign otherwise. Errors name the entry.
    private func checkRemnant(_ name: String, of current: DraftRecord) throws(TackError) -> RemnantCheck {
        if isNamed(name, prefix: ".\(DraftStore.recordName).", suffix: ".tmp") { return try checkRecordRemnant(name, of: current) }
        if isNamed(name, prefix: ".\(DraftStore.boardName).", suffix: ".creating") { return try checkCreationRemnant(name) }
        return .foreign
    }

    /// Whether `name`, a record temporary's name in the draft's folder, holds what `placeRecord` can
    /// leave there when stopped: a regular file, not a link, that is empty, holds the first bytes of
    /// `current` as draft.json holds it, or holds a whole record of this draft with `current`'s
    /// creation date written exactly as `DraftRecord.encoded` writes it. An entry gone by the time it is
    /// read leaves nothing to move or remove. Errors name the entry.
    private func checkRecordRemnant(_ name: String, of current: DraftRecord) throws(TackError) -> RemnantCheck {
        let path = folder.appending(path: name).filePath
        switch try readRegularFile(name, in: lease, path: path) {
        case .missing: return .gone
        case .notAFile: return .foreign
        case .contents(let bytes, let file):
            let encoded = current.encoded()
            if bytes.isEmpty || (bytes.count < encoded.count && encoded.starts(with: bytes)) { return .record(file) }
            do throws(DraftStoreError) {
                let record = try DraftRecord.parse(bytes, id: id, folder: folder.filePath)
                return record.created == current.created && record.encoded() == bytes ? .record(file) : .foreign
            } catch {
                return .foreign
            }
        }
    }

    /// Whether `name`, a board creation folder's name in the draft's folder, holds what `createBoard`
    /// can leave there when stopped: a folder, not a link, that is empty or holds only an empty images
    /// folder, not a link, and, beside it, a regular board.json, not a link, holding the first bytes, or
    /// all, of an empty board's board.json in a format Tack reads. Each entry is opened through the folder above it without
    /// following a link. An entry gone by the time it is opened leaves nothing to move or remove.
    /// Errors name the entry.
    private func checkCreationRemnant(_ name: String) throws(TackError) -> RemnantCheck {
        let path = folder.appending(path: name).filePath
        let creation = openat(lease, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard creation >= 0 else {
            switch errno {
            case ENOENT: return .gone
            // O_NOFOLLOW with O_DIRECTORY refuses a link with ENOTDIR, or ELOOP.
            case ENOTDIR, ELOOP: return .foreign
            case let failure: throw .io(operation: "open", path: path, errno: failure)
            }
        }
        defer { close(creation) }
        let made = try FileID(of: creation, path: path)
        let children = try entries(of: creation, path: path).sorted()
        if children.isEmpty { return .creation(folder: made, images: nil, boardFile: nil) }
        guard children == ["images"] || children == ["board.json", "images"] else { return .foreign }
        let imagesPath = "\(path)/images"
        let images = openat(creation, "images", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard images >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR, ELOOP: return .foreign
            case let failure: throw .io(operation: "open", path: imagesPath, errno: failure)
            }
        }
        defer { close(images) }
        let imagesFolder = try FileID(of: images, path: imagesPath)
        guard try entries(of: images, path: imagesPath).isEmpty else { return .foreign }
        guard children.contains("board.json") else { return .creation(folder: made, images: imagesFolder, boardFile: nil) }
        guard case .contents(let bytes, let boardFile) = try readRegularFile("board.json", in: creation, path: "\(path)/board.json") else {
            return .foreign
        }
        guard BoardFile.emptyBoards.contains(where: { $0.starts(with: bytes) }) else { return .foreign }
        return .creation(folder: made, images: imagesFolder, boardFile: boardFile)
    }

    /// Removes `name`, an entry of the draft's folder that `checkRemnant` found to be the remnant
    /// `found`, once a fresh check finds it still that remnant: a record temporary, or a board creation
    /// folder after its board.json and then its images folder, each only while its name still leads to
    /// the entry checked, links not followed. A change made between that check and a removal goes
    /// unseen. Gives false, removing no more, when the entry is no longer the one found or a folder
    /// holds more by its removal; an entry gone counts as removed. Errors name the entry.
    private func removeRemnant(_ name: String, found: RemnantCheck, of current: DraftRecord) throws(TackError) -> Bool {
        let now = try checkRemnant(name, of: current)
        if now == .gone { return true }
        guard now == found else { return false }
        let path = folder.appending(path: name).filePath
        switch found {
        case .gone, .foreign:
            preconditionFailure("only a remnant the draft's own writes left is removed, not \(found) at \(path)")
        case .record(let file):
            return try removeEntry(name, in: lease, ifStill: file, path: path)
        case .creation(let made, let images, let boardFile):
            let creation = openat(lease, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard creation >= 0 else {
                switch errno {
                case ENOENT: return true
                case ENOTDIR, ELOOP: return false
                case let failure: throw .io(operation: "open", path: path, errno: failure)
                }
            }
            defer { close(creation) }
            guard try FileID(of: creation, path: path) == made else { return false }
            if let boardFile, try !removeEntry("board.json", in: creation, ifStill: boardFile, path: "\(path)/board.json") { return false }
            if let images, try !removeEntry("images", in: creation, ifStill: images, path: "\(path)/images") { return false }
            return try removeEntry(name, in: lease, ifStill: made, path: path)
        }
    }

    /// The board `record` names, by its folder's inode, and the last drop begun on it, for a change to
    /// the draft: refused while a save is under way and while the record names no board.
    func holding(_ record: DraftRecord) throws(DraftStoreError) -> (board: UInt64, drop: DraftRecord.Drop) {
        switch record.state {
        case .reserved: throw .notADraft(folder: folder.filePath, .boardNotMade)
        case .moving(_, _, let destination): throw .notADraft(folder: folder.filePath, .saveUnfinished(destination: destination))
        case .holding(let board, let drop): return (board, drop)
        }
    }

    /// Save As of the draft: copies the board its record names, opened without following a link and
    /// checked to be that folder, to `destination` as `DraftStore.copyBoard` copies a board. The draft
    /// stays as it is.
    public func copyBoard(to destination: ConfirmedDestination) throws(DraftStoreError) -> BoardCopied {
        operations.lock()
        defer { operations.unlock() }
        return try store.copy(to: destination) { () throws(DraftStoreError) in
            let (inode, _) = try holding(readRecord())
            try checkBoard(inode)
            return try CopySource(root: try openBoard(inode), folder: BoardFolder(url: boardURL))
        }
    }

    /// Checks that the draft's path still leads to the folder this process holds the lease of and that
    /// the board in it is a folder, not a link or a file, of inode `board`.
    func checkBoard(_ board: UInt64) throws(DraftStoreError) {
        guard leadsToHeldFolder() else { throw .notADraft(folder: folder.filePath, .folderReplaced) }
        var info = stat()
        guard fstatat(lease, DraftStore.boardName, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { throw .notADraft(folder: folder.filePath, .boardMissing) }
            throw .tack(.io(operation: "stat", path: boardURL.filePath, errno: errno))
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { throw .notADraft(folder: folder.filePath, .boardNotAFolder) }
        guard UInt64(info.st_ino) == board else { throw .notADraft(folder: folder.filePath, .boardReplaced) }
    }

    /// Adds `imports` as the round `round` to the sheet `target` means of the draft's board, the folder
    /// `board` is open on: a panel per import in the order given, all in one row. Each image the add
    /// stores is recorded in `stored`, when given: the first drop's record of what its rollback may
    /// remove. `check` and `onAppend` are given the board as `BoardFolder.addRound` gives it.
    func add(
        _ imports: [ImportRequest], as round: RoundID, to target: SheetTarget, in board: Int32, recording stored: PublishedImages?,
        checking check: (Board) throws(TackError) -> Void = { _ in }, onAppend: (Board) -> Void = { _ in }
    ) throws(DraftStoreError) -> RoundAdded {
        guard !imports.isEmpty else { throw .tack(.nothingToAdd) }
        let folder = BoardFolder(url: boardURL)
        // A drop's images go in one row; `imports` is not empty, so the count is a valid ColumnCount.
        var wasThere = true
        let added = try tack { () throws(TackError) in
            try folder.addRound(
                imports, columns: ColumnCount(imports.count)!, id: round, to: .sheet(target), in: board, recording: stored, checking: check
            ) { board in
                wasThere = false
                onAppend(board)
            }
        }
        return RoundAdded(board: added.board, round: added.round, wasThere: wasThere, thumbnailFailures: added.thumbnailFailures)
    }

    /// Saves the draft: moves its board, the same folder, to `destination`, whose name must end in
    /// .tack and be free. The move is one rename, which never replaces anything at the destination, so
    /// a writer holding the board's folder open goes on writing to it there. The draft's record says
    /// where the board is going before the rename, so recovery can tell a finished save from one that
    /// never happened. Once the board has moved, the draft's folder is removed. A destination at which a
    /// file the board stores would have a path too long to look up, as given or through its folder's
    /// real path, is refused as `BoardDestination.checkStoredPathsFit` refuses it.
    public func move(to destination: ConfirmedDestination) throws(DraftStoreError) -> DraftSaved {
        operations.lock()
        defer { operations.unlock() }
        return try BoardDestination.with(destination) { (destination) throws(DraftStoreError) in
            try destination.checkPlacement(outside: store)
            try destination.checkFree()
            try checkSameVolume(as: destination)
            try destination.checkStoredPathsFit(resolved: try destination.resolvedPath(), operation: "move")
            let inode = try recordMove(to: destination)
            let moved = try publishMove(to: destination, inode: inode)
            let board = URL(filePath: moved.board)
            if let flush = moved.flushFailed {
                return DraftSaved(board: board, folderLeft: .flushFailed(flush))
            }
            return DraftSaved(board: board, folderLeft: forget(move: inode, to: moved.board))
        }
    }

    /// Fails with other-volume when `destination`'s folder is on another volume than the draft. The
    /// volumes are told apart by file system id: the volumes of an APFS volume group, such as the
    /// system volume and the data volume, report the same device in stat.
    func checkSameVolume(as destination: BoardDestination) throws(DraftStoreError) {
        let held = try volume(of: lease, path: folder.filePath)
        let there = try volume(of: destination.folder, path: destination.folderPath)
        guard held == there else { throw .otherVolume(board: boardURL.filePath, destination: destination.path) }
    }

    /// Checks the board the draft's record names as `checkBoard` does and records that a save is
    /// moving it to `destination`; gives the board folder's inode.
    func recordMove(to destination: BoardDestination) throws(DraftStoreError) -> UInt64 {
        let record = try readRecord()
        let (inode, drop) = try holding(record)
        try checkBoard(inode)
        try writeRecord(DraftRecord(
            id: id, created: record.created, state: .moving(board: inode, drop: drop, destination: try destination.resolvedPath())))
        return inode
    }

    /// Moves the draft's board to `destination` as `moveBoard` does, then flushes the destination's
    /// folder. The draft's record must say this save is moving the board of inode `inode`: a record
    /// that cannot be read refuses the move and is reported left moving, and one that says no save is
    /// under way refuses it plainly. When the destination's folder has another real path by then than
    /// the record names, as after a folder above it was renamed, the record is rewritten to name the
    /// destination through that path before the rename, once `BoardDestination.checkStoredPathsFit`
    /// has passed it, and a further change of that path found just before the rename refuses the move. When the move is refused after the record was read, or by
    /// the rename, the board stayed, so the record is set back to say so, only while it still names
    /// this save as last written; a record that cannot be set back is reported with the refusal.
    ///
    /// Gives the board's path as the record names it, through the destination folder's real path,
    /// and why the flush failed, which names the destination's folder as given: the board has moved
    /// all the same. A folder renamed after the last check leaves that path out of date.
    @discardableResult
    func publishMove(to destination: BoardDestination, inode: UInt64) throws(DraftStoreError) -> (board: String, flushFailed: TackError?) {
        let record: DraftRecord
        do throws(DraftStoreError) {
            record = try readRecord()
        } catch {
            throw .leftBehind(error, folder: folder.filePath, .recordLeftMoving(error))
        }
        guard case .moving(inode, let drop, var landing) = record.state else {
            throw .notADraft(folder: folder.filePath, .recordInvalid("it says no save of the board is under way"))
        }
        // The destinations this save has had the record name: a rewrite whose flush failed has already
        // put the new one in place.
        var named = [landing]
        do throws(DraftStoreError) {
            let resolved = try destination.resolvedPath()
            try destination.checkStoredPathsFit(resolved: resolved, operation: "move")
            if resolved != landing {
                named.append(resolved)
                try writeRecord(DraftRecord(id: id, created: record.created, state: .moving(board: inode, drop: drop, destination: resolved)))
                landing = resolved
            }
            try moveBoard(to: destination, inode: inode, at: landing)
        } catch {
            do throws(DraftStoreError) {
                let current = try readRecord()
                guard case .moving(inode, drop, let destination) = current.state, named.contains(destination) else {
                    throw .notADraft(folder: folder.filePath, .recordInvalid("it no longer names this save"))
                }
                try writeRecord(DraftRecord(id: id, created: current.created, state: .holding(board: inode, drop: drop)))
            } catch let restore {
                throw .leftBehind(error, folder: folder.filePath, .recordLeftMoving(restore))
            }
            throw error
        }
        guard fsync(destination.folder) == 0 else { return (landing, .io(operation: "flush", path: destination.folderPath, errno: errno)) }
        return (landing, nil)
    }

    /// Renames the draft's board to `destination`, refusing to replace anything there, once the
    /// destination's placement has passed again, the board is still the folder of inode `inode` and,
    /// when `expected` is given, the destination's path through its folder's real path is still
    /// `expected`: another path refuses the move as replaced.
    func moveBoard(to destination: BoardDestination, inode: UInt64, at expected: String? = nil) throws(DraftStoreError) {
        try destination.checkPlacement(outside: store)
        try checkBoard(inode)
        if let expected, try destination.resolvedPath() != expected {
            throw .tack(.replaced(operation: "move", path: destination.path))
        }
        guard renameatx_np(lease, DraftStore.boardName, destination.folder, destination.name, UInt32(RENAME_EXCL)) == 0 else {
            let failure = errno
            if failure == EEXIST { throw .tack(.boardExists(path: destination.path)) }
            if failure == EXDEV { throw .otherVolume(board: boardURL.filePath, destination: destination.path) }
            throw .tack(.io(operation: "move", path: destination.path, errno: failure))
        }
    }

    /// Removes the draft's record and folder once its board, the folder of inode `inode`, has moved to
    /// `destination`: only while the board is there as `isBoard` checks it, the draft's path still
    /// leads to the folder held, the record is still this save's, naming that board and that
    /// destination, and the folder holds nothing but the record and remnants of the draft's own stopped
    /// writes, as `checkRemnant` tells them against that record. Every entry is looked at before any is
    /// removed; the remnants go first, as `removeRemnant` removes them, then the record, then the
    /// folder. Gives why the record and folder stay otherwise.
    func forget(move inode: UInt64, to destination: String) -> Leftover? {
        do throws(DraftStoreError) {
            guard try isBoard(at: destination, inode: inode) else { return .boardNotAtDestination }
        } catch {
            guard case .tack(let failure) = error else { preconditionFailure("isBoard fails only with a tack error, not \(error)") }
            return .removalFailed(failure)
        }
        guard leadsToHeldFolder() else { return .folderReplaced }
        let current: DraftRecord
        do throws(DraftStoreError) {
            current = try readRecord()
        } catch {
            return .unknownEntries([DraftStore.recordName])
        }
        guard case .moving(inode, _, destination) = current.state else { return .unknownEntries([DraftStore.recordName]) }
        var remnants: [(name: String, found: RemnantCheck)] = []
        do throws(TackError) {
            for name in try entries(of: lease, path: folder.filePath).sorted() where name != DraftStore.recordName {
                remnants.append((name, try checkRemnant(name, of: current)))
            }
        } catch {
            return .removalFailed(error)
        }
        let unknown = remnants.filter { $0.found == .foreign }.map(\.name)
        guard unknown.isEmpty else { return .unknownEntries(unknown) }
        for remnant in remnants {
            do throws(TackError) {
                guard try removeRemnant(remnant.name, found: remnant.found, of: current) else { return .unknownEntries([remnant.name]) }
            } catch {
                return .removalFailed(error)
            }
        }
        guard unlinkat(lease, DraftStore.recordName, 0) == 0 else {
            return .removalFailed(.io(operation: "remove", path: folder.appending(path: DraftStore.recordName).filePath, errno: errno))
        }
        guard rmdir(folder.filePath) == 0 else { return .removalFailed(.io(operation: "remove", path: folder.filePath, errno: errno)) }
        return nil
    }

    /// Empties and removes `board`, the board the draft's first drop created, holding the board's
    /// writer lock from the check to the removal, so no writer commits in between: only a board still
    /// at the draft's board name, links not followed, at revision 0, holding nothing but what the
    /// drop made, as `emptyBoard` checks it. A board moved or renamed out of the draft's folder, or
    /// with another entry at its name, belongs where it is now, its rounds another writer's: the draft's
    /// cleanup leaves it, unread. Images another writer stored in the board meanwhile are not the
    /// drop's: the board then stays, with them, and a writer waiting for the lock commits to it.
    /// Gives why the board stays, or nil once it is removed or no longer at the draft's board name.
    private func discardBoard(_ board: CreatedBoard) -> Leftover? {
        let path = boardURL.filePath
        while flock(board.descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { return .removalFailed(.io(operation: "lock", path: path, errno: errno)) }
        }
        defer { flock(board.descriptor, LOCK_UN) }
        let held: FileID
        do throws(TackError) {
            held = try FileID(of: board.descriptor, path: path)
        } catch {
            return .removalFailed(error)
        }
        switch checkEntry(DraftStore.boardName, in: lease, against: held) {
        case .made: break
        case .replaced, .lookupFailed(errno: ENOENT): return nil
        case .lookupFailed(let failure): return .removalFailed(.io(operation: "stat", path: path, errno: failure))
        }
        let boardFile = boardURL.appending(path: "board.json").filePath
        do throws(TackError) {
            let current = try BoardFile.parse(readFile("board.json", in: board.descriptor, path: boardFile), file: boardFile)
            guard current.revision == Revision(0) else { return .roundCommitted(revision: current.revision) }
        } catch {
            return .boardUnreadable(error)
        }
        do throws(TackError) {
            let unknown = try emptyBoard(board, at: held)
            guard unknown.isEmpty else { return .unknownEntries(unknown) }
        } catch {
            return .removalFailed(error)
        }
        guard checkEntry(DraftStore.boardName, in: lease, against: held) == .made else { return nil }
        guard unlinkat(lease, DraftStore.boardName, AT_REMOVEDIR) == 0 else {
            return .removalFailed(.io(operation: "remove", path: path, errno: errno))
        }
        return nil
    }

    /// Removes from the board folder `created` holds, the folder `held` identifies, what the draft's
    /// first drop made in it: board.json and the images folder as `createBoard` made them, and each
    /// image the drop stored, as `PublishedImages` names it. An entry is the drop's only while its name
    /// leads to the file the drop made, links not followed: a name shaped like a stored image's proves
    /// nothing. When the folder holds anything else, removes nothing and gives those entries, by their
    /// paths in the draft's folder. Before each removal it checks again that the board is at the
    /// draft's board name and its images folder at its own; a change between such a check and the
    /// removal after it goes unseen.
    private func emptyBoard(_ created: CreatedBoard, at held: FileID) throws(TackError) -> [String] {
        let board = created.descriptor
        let path = boardURL.filePath
        let imagesPath = "\(path)/images"
        var unknown = try entries(of: board, path: path)
            .filter { $0 != "board.json" && $0 != "images" }.map { "\(DraftStore.boardName)/\($0)" }
        if checkEntry("board.json", in: board, against: created.manifest) != .made {
            unknown.append("\(DraftStore.boardName)/board.json")
        }
        let images = openat(board, "images", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard images >= 0 else { throw .io(operation: "open", path: imagesPath, errno: errno) }
        defer { close(images) }
        guard try FileID(of: images, path: imagesPath) == created.images else {
            return (unknown + ["\(DraftStore.boardName)/images"]).sorted()
        }
        let stored = created.published.stored
        let names = try entries(of: images, path: imagesPath)
        for name in names {
            let made = stored[name].map { checkEntry(name, in: images, against: $0) == .made } ?? false
            if !made { unknown.append("\(DraftStore.boardName)/images/\(name)") }
        }
        guard unknown.isEmpty else { return unknown.sorted() }
        func inPlace() -> Bool {
            checkEntry(DraftStore.boardName, in: lease, against: held) == .made
                && checkEntry("images", in: board, against: created.images) == .made
        }
        for name in names {
            guard inPlace(), let id = stored[name], checkEntry(name, in: images, against: id) == .made else {
                return ["\(DraftStore.boardName)/images/\(name)"]
            }
            guard unlinkat(images, name, 0) == 0 else { throw .io(operation: "remove", path: "\(imagesPath)/\(name)", errno: errno) }
        }
        guard inPlace() else { return ["\(DraftStore.boardName)/images"] }
        guard unlinkat(board, "images", AT_REMOVEDIR) == 0 else { throw .io(operation: "remove", path: imagesPath, errno: errno) }
        guard checkEntry(DraftStore.boardName, in: lease, against: held) == .made,
              checkEntry("board.json", in: board, against: created.manifest) == .made
        else { return ["\(DraftStore.boardName)/board.json"] }
        guard unlinkat(board, "board.json", 0) == 0 else {
            throw .io(operation: "remove", path: "\(path)/board.json", errno: errno)
        }
        return []
    }

    /// The draft's record as draft.json holds it now.
    /// A link, a folder or a pipe in its place is refused unread, as `readRegularFile` says. A draft
    /// opened for the Trash only has no record, also when its folder has come to hold one: opening
    /// the draft again reads it.
    func readRecord() throws(DraftStoreError) -> DraftRecord {
        guard !trashOnly else { throw .notADraft(folder: folder.filePath, .recordMissing) }
        let path = folder.appending(path: DraftStore.recordName).filePath
        switch try tack({ () throws(TackError) in try readRegularFile(DraftStore.recordName, in: lease, path: path) }) {
        case .missing: throw .notADraft(folder: folder.filePath, .recordMissing)
        case .notAFile: throw .notADraft(folder: folder.filePath, .recordNotAFile)
        case .contents(let data, _): return try DraftRecord.parse(data, id: id, folder: folder.filePath)
        }
    }

    /// Writes the draft's first record; when that fails, removes what the draft made and gives the
    /// failure.
    func writeFirstRecordOrDiscard() throws(DraftStoreError) {
        var placed = false
        do throws(DraftStoreError) {
            try writeFirstRecord(DraftRecord(id: id, created: Date(), state: .reserved), placed: &placed)
        } catch {
            throw discard(after: error, placedRecord: placed, createdBoard: nil)
        }
    }

    /// Writes the draft's first record as `writeRecord` does, but refuses to replace a record already
    /// there; sets `placed` once the record is in place, also when the flush after it fails.
    func writeFirstRecord(_ record: DraftRecord, placed: inout Bool) throws(DraftStoreError) {
        try placeRecord(record, flags: UInt32(RENAME_EXCL), placed: &placed)
    }

    /// Replaces the draft's record with `record`: written to a temporary file in the draft's folder,
    /// flushed, and renamed over draft.json, so a reader finds the whole old record or the whole new
    /// one; the folder is flushed after the rename.
    func writeRecord(_ record: DraftRecord) throws(DraftStoreError) {
        var placed = false
        try placeRecord(record, flags: 0, placed: &placed)
    }

    /// Writes `record` to a temporary file in the draft's folder and renames it to draft.json with
    /// renamex_np's `flags`, setting `placed` once the rename has put it there, then flushes the folder.
    private func placeRecord(_ record: DraftRecord, flags: UInt32, placed: inout Bool) throws(DraftStoreError) {
        let temporary = ".\(DraftStore.recordName).\(UUID().uuidString.lowercased()).tmp"
        let recordPath = folder.appending(path: DraftStore.recordName).filePath
        try tack { () throws(TackError) in
            _ = try writeNewFile(temporary, in: lease, path: folder.appending(path: temporary).filePath, contents: record.encoded())
        }
        guard renameatx_np(lease, temporary, lease, DraftStore.recordName, flags) == 0 else {
            let failure = errno
            unlinkat(lease, temporary, 0)
            throw .tack(.io(operation: "write", path: recordPath, errno: failure))
        }
        placed = true
        guard fsync(lease) == 0 else { throw .tack(.io(operation: "flush", path: folder.filePath, errno: errno)) }
    }

    /// Removes the draft's folder and all in it after `failure` stopped the draft's first round, once
    /// the draft placed its first record, and gives the error to report: `failure`, or, when the
    /// folder could not all be removed, `failure` with the entry left and why.
    func discard(after failure: DraftStoreError, createdBoard: CreatedBoard?) -> DraftStoreError {
        discard(after: failure, placedRecord: true, createdBoard: createdBoard)
    }

    /// Removes the draft's folder after `failure` as `discard(after:createdBoard:)` does, taking the
    /// record as the draft's only when `placedRecord` says the draft put it there.
    private func discard(after failure: DraftStoreError, placedRecord: Bool, createdBoard: CreatedBoard?) -> DraftStoreError {
        let path = folder.filePath
        guard leadsToHeldFolder() else { return .leftBehind(failure, folder: path, .folderReplaced) }
        if let createdBoard, let kept = discardBoard(createdBoard) { return .leftBehind(failure, folder: path, kept) }
        let names: [String]
        do throws(TackError) {
            names = try entries(of: lease, path: path)
        } catch {
            return .leftBehind(failure, folder: path, .removalFailed(error))
        }
        // A record this draft did not write, one that does not read as this draft's, stays with the rest.
        var ownsRecord = false
        if placedRecord {
            do throws(DraftStoreError) {
                switch try readRecord().state {
                case .reserved: ownsRecord = true
                case .holding(let board, _): ownsRecord = board == createdBoard?.inode
                case .moving: ownsRecord = false
                }
            } catch {
                ownsRecord = false
            }
        }
        let unknown = names.filter { $0 != DraftStore.recordName || !ownsRecord }.sorted()
        guard unknown.isEmpty else { return .leftBehind(failure, folder: path, .unknownEntries(unknown)) }
        if !names.isEmpty, unlinkat(lease, DraftStore.recordName, 0) != 0 {
            let recordPath = folder.appending(path: DraftStore.recordName).filePath
            return .leftBehind(failure, folder: path, .removalFailed(.io(operation: "remove", path: recordPath, errno: errno)))
        }
        guard rmdir(path) == 0 else {
            return .leftBehind(failure, folder: path, .removalFailed(.io(operation: "remove", path: path, errno: errno)))
        }
        return failure
    }

    /// Whether the draft's path still leads to the folder this process holds the lease of, links not
    /// followed.
    func leadsToHeldFolder() -> Bool {
        var atPath = stat()
        var held = stat()
        return lstat(folder.filePath, &atPath) == 0 && fstat(lease, &held) == 0
            && atPath.st_dev == held.st_dev && atPath.st_ino == held.st_ino
    }

}

/// What an entry of a draft's folder, beside its record and its board, was found to be when looked at.
private enum RemnantCheck: Equatable {
    /// No entry has the name: nothing to move or remove.
    case gone
    /// A record temporary a stopped `placeRecord` left, the file `file` identifies.
    case record(FileID)
    /// A board creation folder a stopped `createBoard` left, the folder `folder` identifies, holding
    /// the images folder and board.json these identify, each when there.
    case creation(folder: FileID, images: FileID?, boardFile: FileID?)
    /// An entry the draft's own writes do not leave.
    case foreign
}

/// Removes `name`, a file or an empty folder, from the folder `parent` is open on while it is still
/// the entry `id` identifies, links not followed. Gives false, removing nothing, when another entry
/// has the name or the folder holds something; an entry gone counts as removed. Errors name `path`.
private func removeEntry(_ name: String, in parent: Int32, ifStill id: FileID, path: String) throws(TackError) -> Bool {
    var info = stat()
    guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
        let failure = errno
        if failure == ENOENT { return true }
        throw .io(operation: "stat", path: path, errno: failure)
    }
    guard FileID(info) == id else { return false }
    let isFolder = (info.st_mode & S_IFMT) == S_IFDIR
    guard unlinkat(parent, name, isFolder ? AT_REMOVEDIR : 0) == 0 else {
        let failure = errno
        if isFolder && failure == ENOTEMPTY { return false }
        throw .io(operation: "remove", path: path, errno: failure)
    }
    return true
}

/// The board a draft's first drop created, held open from its creation, so the drop's cleanup locks
/// and reads that folder wherever its name leads by then, and removes only what the drop made in it.
final class CreatedBoard: Sendable {
    /// The board folder, open for reading; its flock is the board's writer lock. Closed when the
    /// object goes, so only the store's own code in this file reads the number.
    fileprivate let descriptor: Int32
    /// The board folder's inode, which the draft's record names.
    let inode: UInt64
    /// The board.json the board was created with.
    fileprivate let manifest: FileID
    /// The images folder the board was created with.
    fileprivate let images: FileID
    /// The images the first drop stored in the board.
    let published = PublishedImages()

    init(descriptor: Int32, inode: UInt64, manifest: FileID, images: FileID) {
        self.descriptor = descriptor
        self.inode = inode
        self.manifest = manifest
        self.images = images
    }

    deinit { close(descriptor) }
}

/// Whether `name`, in the folder `folder` is open on, is an entry of file type `type`, links not
/// followed.
private func hasEntry(_ name: String, in folder: Int32, ofType type: mode_t) -> Bool {
    var info = stat()
    return fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && (info.st_mode & S_IFMT) == type
}

/// Whether `name` is `prefix`, a lowercase uuid string, then `suffix`, as temporary entries are named.
private func isNamed(_ name: String, prefix: String, suffix: String) -> Bool {
    guard name.hasPrefix(prefix), name.hasSuffix(suffix), name.count > prefix.count + suffix.count else { return false }
    let id = String(name.dropFirst(prefix.count).dropLast(suffix.count))
    return UUID(uuidString: id) != nil && id == id.lowercased()
}

/// Whether the draft folder `lease` is open on, the folder at `path` of the draft `id`, is a first drop
/// stopped before its record was in place: nothing, not even a link, has the record's name, and the
/// folder holds nothing else, as `entriesBeyondStoppedFirstDrop` tells it. Errors name the entry.
private func isStoppedFirstDrop(_ lease: Int32, path: String, id: DraftID) throws(TackError) -> Bool {
    var info = stat()
    guard fstatat(lease, DraftStore.recordName, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else { return false }
    return try entriesBeyondStoppedFirstDrop(in: lease, path: path, id: id).isEmpty
}

/// The entries of the draft folder `lease` is open on, the folder at `path` of the draft `id`, that a
/// first drop stopped before its record was in place does not leave there, sorted: all but one record
/// temporary, named as `placeRecord` names one, a regular file, not a link, holding what
/// `isReservedRecordStart` takes. Every record temporary counts among them when there are more than
/// one, and so does draft.json. An entry gone by the time it is read leaves nothing. Errors name the
/// entry.
private func entriesBeyondStoppedFirstDrop(in lease: Int32, path: String, id: DraftID) throws(TackError) -> [String] {
    var temporaries: [String] = []
    var more: [String] = []
    for name in try entries(of: lease, path: path) {
        guard isNamed(name, prefix: ".\(DraftStore.recordName).", suffix: ".tmp") else {
            more.append(name)
            continue
        }
        switch try readRegularFile(name, in: lease, path: "\(path)/\(name)") {
        case .missing: continue
        case .notAFile: more.append(name)
        case .contents(let bytes, _): if isReservedRecordStart(bytes, of: id) { temporaries.append(name) } else { more.append(name) }
        }
    }
    if temporaries.count > 1 { more += temporaries }
    return more.sorted()
}

/// Whether `bytes` are empty or the first bytes, or all, of a reserved record of the draft `id` as
/// `DraftRecord.encoded` writes one, created at any time: bytes as far as the creation date as the
/// record has them, then, within the date, the start of a date and time of day that exist, and past a
/// whole date, the record created then.
private func isReservedRecordStart(_ bytes: Data, of id: DraftID) -> Bool {
    let epoch = Date(timeIntervalSince1970: 0)
    let template = DraftRecord(id: id, created: epoch, state: .reserved).encoded()
    let formatter = ISO8601DateFormatter()
    let form = Data(formatter.string(from: epoch).utf8)
    guard let date = template.range(of: form) else {
        preconditionFailure("a reserved record holds its creation date: \(String(decoding: template, as: UTF8.self))")
    }
    let head = template[..<date.lowerBound]
    if bytes.count <= head.count { return head.starts(with: bytes) }
    guard bytes.starts(with: head) else { return false }
    let written = String(decoding: bytes.dropFirst(head.count).prefix(form.count), as: UTF8.self)
    // A date cut after any character exists when one of these ends completes it: after the first
    // digit of a month or a day, the second is a 1 in the first end and a 0 in the second, and one of
    // the two is in range whenever any digit is; after the first digit of a time's number, a 0 is.
    let ends = ["2001-01-01T00:00:00Z", "2001-10-10T00:00:00Z"]
    let dates = ends.compactMap { (end) -> Date? in
        let text = written + end.dropFirst(written.count)
        // The formatter also reads dates it would not write, such as one at hour 24.
        return formatter.date(from: text).flatMap { formatter.string(from: $0) == text ? $0 : nil }
    }
    guard let created = dates.first else { return false }
    if written.utf8.count < form.count { return true }
    let whole = DraftRecord(id: id, created: created, state: .reserved).encoded()
    return bytes.count <= whole.count && whole.starts(with: bytes)
}

/// A board name as chosen and the identity of the folder it was chosen in.
public struct ConfirmedDestination: Equatable, Sendable {
    /// The destination as given, including any links in its path.
    public let url: URL
    /// The device and inode of the folder containing the name.
    fileprivate let device: dev_t
    fileprivate let inode: ino_t

    /// Follows links to the folder containing `url` without looking up the board itself.
    /// Fails with io if the folder cannot be identified or the path names something else.
    public static func confirming(_ url: URL) throws(DraftStoreError) -> Self {
        let parent = url.deletingLastPathComponent().filePath
        var info = stat()
        guard stat(parent, &info) == 0 else {
            let failure = errno
            throw .tack(.io(operation: "stat", path: parent, errno: failure))
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { throw .tack(.io(operation: "stat", path: parent, errno: ENOTDIR)) }
        return Self(url: url, device: info.st_dev, inode: info.st_ino)
    }
}

/// The folder a save or a copy names its board in, open from the checks until the board is placed
/// there, so the folder checked is the folder written to.
struct BoardDestination {
    /// The destination's folder, open for searching.
    let folder: Int32
    /// The destination as given.
    let url: URL
    /// The destination's path.
    let path: String
    /// The destination's folder's path, as given.
    let folderPath: String
    /// The board's name in the folder.
    let name: String

    /// Runs `body` with the confirmed folder held open. Fails with board-name for a name without
    /// .tack, io if the folder cannot be opened or identified, or destination-folder-changed if
    /// the path leads to a different folder.
    static func with<T>(_ confirmed: ConfirmedDestination, _ body: (BoardDestination) throws(DraftStoreError) -> T) throws(DraftStoreError) -> T {
        let destination = confirmed.url
        let path = destination.filePath
        guard destination.pathExtension == BoardFolder.fileExtension else { throw .tack(.boardNameWithoutExtension(path: path)) }
        let parent = destination.deletingLastPathComponent().filePath
        let folder = open(parent, O_SEARCH | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { throw .tack(.io(operation: "open", path: parent, errno: errno)) }
        defer { close(folder) }
        var info = stat()
        guard fstat(folder, &info) == 0 else {
            let failure = errno
            throw .tack(.io(operation: "fstat", path: parent, errno: failure))
        }
        guard info.st_dev == confirmed.device, info.st_ino == confirmed.inode else { throw .destinationFolderChanged(path: parent) }
        return try body(BoardDestination(
            folder: folder, url: destination, path: path, folderPath: parent, name: destination.lastPathComponent))
    }

    /// Fails with destination-inside when the destination's folder is a board's folder or the draft
    /// store's, or lies inside one: walks up from it through ".." until a folder is its own parent,
    /// refusing a folder whose real name ends in .tack and one that is the store's root by device and
    /// inode. Links on the way to the destination's folder were followed when it was opened, so the
    /// folders walked are where the board would land.
    func checkPlacement(outside store: DraftStore) throws(DraftStoreError) {
        var storeRoot = stat()
        let hasStore = stat(store.root.filePath, &storeRoot) == 0
        guard hasStore || errno == ENOENT else { throw .tack(.io(operation: "stat", path: store.root.filePath, errno: errno)) }
        var current = fcntl(folder, F_DUPFD_CLOEXEC, 0)
        guard current >= 0 else { throw .tack(.io(operation: "open", path: folderPath, errno: errno)) }
        defer { close(current) }
        while true {
            let currentPath = try realPath(of: current, path: folderPath)
            if URL(filePath: currentPath).pathExtension == BoardFolder.fileExtension {
                throw .destinationInside(destination: path, container: currentPath)
            }
            var info = stat()
            guard fstat(current, &info) == 0 else { throw .tack(.io(operation: "stat", path: currentPath, errno: errno)) }
            if hasStore, info.st_dev == storeRoot.st_dev, info.st_ino == storeRoot.st_ino {
                throw .destinationInside(destination: path, container: store.root.filePath)
            }
            let parent = openat(current, "..", O_SEARCH | O_CLOEXEC)
            guard parent >= 0 else { throw .tack(.io(operation: "open", path: "\(currentPath)/..", errno: errno)) }
            var parentInfo = stat()
            guard fstat(parent, &parentInfo) == 0 else {
                let failure = errno
                close(parent)
                throw .tack(.io(operation: "stat", path: "\(currentPath)/..", errno: failure))
            }
            close(current)
            current = parent
            // The root folder is its own parent.
            if parentInfo.st_dev == info.st_dev, parentInfo.st_ino == info.st_ino { return }
        }
    }

    /// The destination's path through its folder's real path, links resolved: where the board goes
    /// in the folder held open, wherever a link on the way to it leads by then.
    func resolvedPath() throws(DraftStoreError) -> String {
        "\(try realPath(of: folder, path: folderPath))/\(name)"
    }

    /// Fails with io ENAMETOOLONG for `operation` when a file the board stores would have a path no
    /// command can look up, as `BoardFolder.checkStoredPathsFit` tells it, at the destination as given
    /// or at `resolved`, its path through its folder's real path; the error names the path refused.
    func checkStoredPathsFit(resolved: String, operation: String) throws(DraftStoreError) {
        for board in [path, resolved] {
            try tack { () throws(TackError) in try BoardFolder.checkStoredPathsFit(at: board, operation: operation) }
        }
    }

    /// Fails with board-exists when an entry of any kind, a link that leads nowhere included, has the
    /// destination's name. Only a refusal ahead of the work: what places the board must still refuse
    /// to replace anything.
    func checkFree() throws(DraftStoreError) {
        var info = stat()
        if fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { throw .tack(.boardExists(path: path)) }
        guard errno == ENOENT else { throw .tack(.io(operation: "stat", path: path, errno: errno)) }
    }
}

/// The file system id of the volume the file `descriptor` is open on is on. Errors name `path`.
func volume(of descriptor: Int32, path: String) throws(DraftStoreError) -> [Int32] {
    var info = statfs()
    guard fstatfs(descriptor, &info) == 0 else { throw .tack(.io(operation: "stat", path: path, errno: errno)) }
    return [info.f_fsid.val.0, info.f_fsid.val.1]
}

/// The absolute path, links resolved, of the file `descriptor` is open on. Errors name `path`.
func realPath(of descriptor: Int32, path: String) throws(DraftStoreError) -> String {
    let name = UnsafeMutablePointer<CChar>.allocate(capacity: Int(MAXPATHLEN))
    defer { name.deallocate() }
    guard fcntl(descriptor, F_GETPATH, name) == 0 else { throw .tack(.io(operation: "resolve", path: path, errno: errno)) }
    return String(cString: name)
}

/// What a draft's record, draft.json, says.
struct DraftRecord: Equatable {
    /// A drop begun on the draft's board: the id its round gets, chosen before its images are
    /// imported, and the board's revision when it began.
    struct Drop: Equatable {
        let round: RoundID
        let base: Revision
    }

    enum State: Equatable {
        /// The draft's folder holds no board of the draft's yet: its first drop has not made one.
        case reserved
        /// The draft's board is Untitled.tack in its folder, the folder of inode `board`; `drop` is the
        /// last drop begun on it.
        case holding(board: UInt64, drop: Drop)
        /// A save is moving the draft's board, the folder of inode `board`, to `destination`; `drop` is
        /// as `holding` says.
        case moving(board: UInt64, drop: Drop, destination: String)
    }

    static let format = 1

    let id: DraftID
    let created: Date
    let state: State

    /// The record as draft.json holds it: pretty-printed with sorted keys.
    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let document = switch state {
        case .reserved:
            RecordDocument(
                format: Self.format, id: id.rawValue, created: created, state: "reserved", board: nil, round: nil, base: nil,
                destination: nil)
        case .holding(let board, let drop):
            RecordDocument(
                format: Self.format, id: id.rawValue, created: created, state: "holding", board: board, round: drop.round.rawValue,
                base: drop.base.value, destination: nil)
        case .moving(let board, let drop, let destination):
            RecordDocument(
                format: Self.format, id: id.rawValue, created: created, state: "moving", board: board, round: drop.round.rawValue,
                base: drop.base.value, destination: destination)
        }
        do {
            return try encoder.encode(document) + Data("\n".utf8)
        } catch {
            preconditionFailure("a draft record holds only strings, integers and a date, which always encode: \(error)")
        }
    }

    /// Parses draft.json as read from `folder`, the folder of the draft `id`. Fails as not a draft,
    /// naming `folder`, when it is not a record of this format, names another draft, or holds a state
    /// it does not know or a state's fields wrong.
    static func parse(_ data: Data, id: DraftID, folder: String) throws(DraftStoreError) -> DraftRecord {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document: RecordDocument
        do {
            document = try decoder.decode(RecordDocument.self, from: data)
        } catch {
            throw .notADraft(folder: folder, .recordInvalid("it is not a draft record"))
        }
        guard document.format == format else {
            throw .notADraft(folder: folder, .recordInvalid("format \(document.format); this version reads format \(format) only"))
        }
        guard document.id == id.rawValue else {
            throw .notADraft(folder: folder, .recordInvalid("it names draft \(document.id)"))
        }
        let drop = document.round.flatMap(RoundID.init(rawValue:)).flatMap { round in
            document.base.map { DraftRecord.Drop(round: round, base: Revision($0)) }
        }
        let state: State
        switch (document.state, document.board, drop, document.destination) {
        case ("reserved", nil, nil, nil) where document.round == nil && document.base == nil: state = .reserved
        case ("holding", let board?, let drop?, nil): state = .holding(board: board, drop: drop)
        case ("moving", let board?, let drop?, let destination?): state = .moving(board: board, drop: drop, destination: destination)
        default:
            throw .notADraft(folder: folder, .recordInvalid(
                "state \"\(document.state)\" with board \(document.board.map(String.init) ?? "none"), round \(document.round ?? "none"), base \(document.base.map(String.init) ?? "none") and destination \(document.destination ?? "none")"))
        }
        return DraftRecord(id: id, created: document.created, state: state)
    }
}

/// draft.json's document.
private struct RecordDocument: Codable {
    let format: Int
    let id: String
    let created: Date
    let state: String
    /// The board folder's inode: absent while reserved.
    let board: UInt64?
    /// The last drop's round id and the revision it began on: absent while reserved.
    let round: String?
    let base: UInt64?
    /// Present only while moving.
    let destination: String?
}

/// What reading a file with `readRegularFile` found.
enum RegularFile {
    /// No entry has the name.
    case missing
    /// The entry is a link, a folder, a pipe or another kind of entry, not a regular file.
    case notAFile
    /// The file's bytes, and the identity of the file they were read from.
    case contents(Data, FileID)
}

/// Reads the regular file `name` in the folder `folder` is open on: opened without following a link
/// in its place and without waiting for a writer, so a link, a folder or a pipe is found unread, and
/// read only once it is a regular file. Errors name `path`.
func readRegularFile(_ name: String, in folder: Int32, path: String) throws(TackError) -> RegularFile {
    let descriptor = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else {
        switch errno {
        case ENOENT: return .missing
        case ELOOP: return .notAFile
        case let failure: throw .io(operation: "open", path: path, errno: failure)
        }
    }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw .io(operation: "read", path: path, errno: errno) }
    guard (info.st_mode & S_IFMT) == S_IFREG else { return .notAFile }
    return .contents(try readToEnd(descriptor, path: path), FileID(info))
}

/// Runs `body`, reporting a failure as a draft error.
func tack<T>(_ body: () throws(TackError) -> T) throws(DraftStoreError) -> T {
    do throws(TackError) {
        return try body()
    } catch {
        throw .tack(error)
    }
}

/// Creates `folder` and each missing folder above it, private to the user. An existing folder, or a
/// link to one, is left as it is.
private func createFolders(_ folder: URL) throws(TackError) {
    let path = folder.filePath
    if mkdir(path, 0o700) == 0 { return }
    switch errno {
    case EEXIST:
        var info = stat()
        guard stat(path, &info) == 0 else { throw .io(operation: "create", path: path, errno: errno) }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { throw .io(operation: "create", path: path, errno: ENOTDIR) }
    case ENOENT:
        try createFolders(folder.deletingLastPathComponent())
        guard mkdir(path, 0o700) == 0 || errno == EEXIST else { throw .io(operation: "create", path: path, errno: errno) }
    case let failure:
        throw .io(operation: "create", path: path, errno: failure)
    }
}

/// Removes the folder `name` names in the folder `parent` is open on, and everything in it, without
/// following a link: a link inside is removed as a link, and a link in the folder's place is not
/// removed. Stops at the first entry it cannot remove, naming it, and leaves what it has not reached.
/// `path` is the folder's path, for errors.
func removeTree(_ name: String, in parent: Int32, path: String) throws(TackError) {
    let folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard folder >= 0 else { throw .io(operation: "open", path: path, errno: errno) }
    defer { close(folder) }
    for entry in try entries(of: folder, path: path) {
        let entryPath = "\(path)/\(entry)"
        var info = stat()
        guard fstatat(folder, entry, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw .io(operation: "remove", path: entryPath, errno: errno)
        }
        if (info.st_mode & S_IFMT) == S_IFDIR {
            try removeTree(entry, in: folder, path: entryPath)
        } else if unlinkat(folder, entry, 0) != 0 {
            throw .io(operation: "remove", path: entryPath, errno: errno)
        }
    }
    guard unlinkat(parent, name, AT_REMOVEDIR) == 0 else { throw .io(operation: "remove", path: path, errno: errno) }
}

/// The names in the folder `folder` is open on, but "." and "..". `path` is the folder's path, for errors.
func entries(of folder: Int32, path: String) throws(TackError) -> [String] {
    // fdopendir takes the descriptor it is given, so it gets one of its own, closed on exec so a
    // process started meanwhile does not inherit it, and with it the lease's flock.
    let own = fcntl(folder, F_DUPFD_CLOEXEC, 0)
    guard own >= 0 else { throw .io(operation: "read", path: path, errno: errno) }
    // The copy shares its read position with every descriptor of the folder's one open, as a lease's
    // copies do: a listing before this one left it at the end, so the listing starts at the start.
    guard lseek(own, 0, SEEK_SET) == 0 else {
        let failure = errno
        close(own)
        throw .io(operation: "read", path: path, errno: failure)
    }
    guard let stream = fdopendir(own) else {
        let failure = errno
        close(own)
        throw .io(operation: "read", path: path, errno: failure)
    }
    defer { closedir(stream) }
    var names: [String] = []
    while true {
        errno = 0
        guard let entry = readdir(stream) else {
            // readdir gives nil at the end and on failure; only a failure sets errno.
            if errno != 0 { throw .io(operation: "read", path: path, errno: errno) }
            return names
        }
        let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
            String(decoding: bytes.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
        }
        if name != "." && name != ".." { names.append(name) }
    }
}
