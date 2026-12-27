import Foundation
import Synchronization
import TackCore

/// Images dropped together on a sheet of a temporary board, to add as one round, one row in the order
/// given, under a round id made once for the drop: the same drop added again, as when what came of it
/// was lost, is added once.
public struct Drop: Equatable, Sendable {
    public let images: [ImportRequest]
    public let sheet: SheetID
    public let round: RoundID

    public init(_ images: [ImportRequest], on sheet: SheetID) {
        self.images = images
        self.sheet = sheet
        round = .generate()
    }
}

/// A write on a temporary board. One runs on a board at a time.
public enum DraftWork: Equatable, Sendable {
    /// Add this drop's images as its round.
    case add(Drop)
    /// Add this drop again, the last one begun on the board, whose add failed: only if it never committed.
    case addAgain(Drop)
    /// Save the board in the confirmed folder by moving it.
    case save(to: ConfirmedDestination)
    /// Copy the board into the confirmed folder and keep the original temporary.
    case copy(to: ConfirmedDestination)
    /// Move the draft's folder to the Trash.
    case trash

    public enum Kind: Equatable, Sendable {
        case adding, saving, copying, trashing
    }

    public var kind: Kind {
        switch self {
        case .add, .addAgain: .adding
        case .save: .saving
        case .copy: .copying
        case .trash: .trashing
        }
    }
}

/// Which operation a completion answers. Only a DraftSession makes one, and no two are the same, in
/// one session or across sessions.
public struct OperationID: Hashable, Sendable {
    fileprivate let value = UUID()
}

/// A write a DraftSession let start: the caller performs it off the main thread, then gives what came
/// of it to `DraftSession.complete`. Its copies are the one operation: the first of them performed
/// does the work.
public struct DraftOperation: Equatable, Sendable {
    public let id: OperationID
    public let draft: Draft
    public let work: DraftWork
    fileprivate let start = OperationStart()

    public static func == (left: DraftOperation, right: DraftOperation) -> Bool {
        left.id == right.id && left.draft === right.draft && left.work == right.work
    }

    /// Runs `work` on `draft` through the store, here: it blocks on the draft's files, so runs off the
    /// main thread. For Trash, `moveToTrash` moves the draft's folder to the Trash, as the Finder does,
    /// synchronously, once the store has found the folder holds only the draft and while the draft's
    /// lease and its operations lock hold; for any other work it is not called. Performed again, by
    /// this copy of the operation or any other, also while it runs, it touches nothing, and what it
    /// gives completes nothing.
    public func perform(movingToTrash moveToTrash: (URL) throws(TrashRefusal) -> Void) -> CompletedOperation {
        guard start.take() else { return CompletedOperation(operation: self, outcome: .performedAlready) }
        let outcome: WorkOutcome
        switch work {
        case .add(let drop):
            outcome = add(drop) { onAppend throws(DraftStoreError) in
                try draft.appendRound(drop.images, as: drop.round, to: .id(drop.sheet), onAppend: onAppend)
            }
        case .addAgain(let drop):
            outcome = add(drop) { onAppend throws(DraftStoreError) in
                try draft.addAgain(drop.images, as: drop.round, to: .id(drop.sheet), onAppend: onAppend)
            }
        case .save(let destination):
            outcome = .saved(save(to: destination))
        case .copy(let destination):
            outcome = .copied(Result { () throws(DraftStoreError) in
                try draft.copyBoard(to: destination)
            })
        case .trash:
            outcome = .trashed(trash(moveToTrash))
        }
        return CompletedOperation(operation: self, outcome: outcome)
    }

    /// What came of `drop`, which `write` adds. After a failure the record is read under the lease the add held, so
    /// no other writer of the record came between. The board `write` told of last is what it wrote when the drop
    /// committed all the same.
    private func add(_ drop: Drop, _ write: ((Board) -> Void) throws(DraftStoreError) -> RoundAdded) -> WorkOutcome {
        var appended: Board?
        do throws(DraftStoreError) {
            return .added(try write { appended = $0 })
        } catch {
            let commit = DropCommit(of: drop.round, given: Result { () throws(DraftStoreError) in try draft.lastDrop() })
            let pieces = commit == .committed ? appended.flatMap { SheetPieces(round: drop.round, on: $0) } : nil
            return .addFailed(error, commit, pieces)
        }
    }

    /// Moves the board to `destination`, unless it holds no round: the store would move a board at
    /// revision 0 too. A board.json that cannot be read is left to the move, which gives its own reason.
    private func save(to destination: ConfirmedDestination) -> Result<DraftSaved, SaveFailure> {
        let board = Result { () throws(TackError) in try BoardFolder.open(at: draft.boardURL).read() }
        if case .success(let board) = board, board.revision == Revision(0) { return .failure(.emptyBoard) }
        return Result { () throws(DraftStoreError) in
            try draft.move(to: destination)
        }.mapError(SaveFailure.init)
    }

    private func trash(_ moveToTrash: (URL) throws(TrashRefusal) -> Void) -> Result<Void, TrashFailure> {
        do throws(DraftStoreError) {
            return try draft.withFolderToTrash { folder in
                Result { () throws(TrashRefusal) in try moveToTrash(folder) }
                    .mapError { TrashFailure.notMoved(path: folder.filePath, reason: $0.reason) }
            }
        } catch {
            return .failure(.refused(error))
        }
    }
}

/// Whether an operation was performed: every copy of the operation holds the one start, which
/// only the first copy performed takes.
private final class OperationStart: Sendable {
    private let taken = Mutex(false)

    /// True the first time it is called, false every time after.
    func take() -> Bool {
        taken.withLock { taken in
            defer { taken = true }
            return !taken
        }
    }
}

/// An operation and what came of it. Only `DraftOperation.perform` makes one, so an outcome is never
/// given with an operation it did not come from.
public struct CompletedOperation: Sendable {
    public let operation: DraftOperation
    fileprivate let outcome: WorkOutcome
}

/// Why the Finder did not move a folder to the Trash, in its words.
public struct TrashRefusal: Error, Equatable, Sendable {
    public let reason: String

    public init(reason: String) {
        self.reason = reason
    }
}

/// "Save this temporary board?", asked once about one board. Only a DraftSession makes one, and it
/// takes an answer only to the question open now: asked again, the board is asked a question of its
/// own.
public struct CloseQuestion: Hashable, Sendable {
    public let draft: DraftID
    fileprivate let value = UUID()
}

/// What asking to start a write on a temporary board gave.
public enum WorkStart: Equatable, Sendable {
    /// The write may run: run it, then complete it.
    case run(DraftOperation)
    /// A write of this kind runs on the board: this one does not start.
    case busy(DraftWork.Kind)
    /// "Save this temporary board?" is open on the board: it is answered first.
    case deciding
    /// The board is no longer a temporary board of this session.
    case retired(Retirement)
}

/// How a temporary board stopped being one.
public enum Retirement: Equatable, Sendable {
    /// It was saved at `board`: all that is left is to reopen it there.
    case saved(board: URL)
    /// Its folder went to the Trash.
    case trashed
}

/// What came of an operation's write, as the store gave it, and for Trash the Finder.
private enum WorkOutcome: Sendable {
    case added(RoundAdded)
    /// With what the drop put on the board, when it committed and the add wrote it.
    case addFailed(DraftStoreError, DropCommit, SheetPieces?)
    case saved(Result<DraftSaved, SaveFailure>)
    case copied(Result<BoardCopied, DraftStoreError>)
    case trashed(Result<Void, TrashFailure>)
    /// Nothing: the operation was performed already.
    case performedAlready
}

/// The answer to "Save this temporary board?".
public enum CloseAnswer: Equatable, Sendable {
    /// Save…, to this destination chosen in the Save panel.
    case save(to: ConfirmedDestination)
    /// Save As…, to this destination, as a save to another volume offers: the board stays temporary,
    /// and is asked about again.
    case copy(to: ConfirmedDestination)
    /// Move to Trash.
    case trash
    /// Cancel, or the Save panel cancelled: the board stays open, and a quit does not go ahead.
    case cancel
}

/// Whether a failed add's drop committed, read from the draft's record and board just after the
/// failure: only a record naming the drop's own round tells, as the store's `lastDrop` gives it.
/// A failure can come after the round committed, when only a flush failed.
public enum DropCommit: Equatable, Sendable {
    /// The drop's round is on the board: the drop is not to be added again.
    case committed
    /// The drop's round is not on the board, which nothing changed since: the same drop, added again, adds it once.
    case notCommitted
    /// The drop's round is not on the board, which changed since the drop began: it may have been there and removed, so
    /// the drop is not to be added again.
    case mayHaveBeenRemoved
    /// The record names another drop as the last begun, or none: what came of this drop is unknown,
    /// and it is neither added again nor taken as committed.
    case recordNamesOther(LastDrop?)
    /// `lastDrop` failed, for this reason, as the store gave it: the record or the board could not be
    /// read, the draft's folder or board is gone or is not the one the draft holds, the record names a
    /// save under way, or the board is at a revision below the one the drop began on. What came of the
    /// drop is unknown.
    case unreadable(DraftStoreError)

    /// What `lastDrop`, read after a failed add of the drop whose round is `round`, says of that drop.
    init(of round: RoundID, given lastDrop: Result<LastDrop?, DraftStoreError>) {
        switch lastDrop {
        case .success(.committed(round)): self = .committed
        case .success(.notCommitted(round)): self = .notCommitted
        case .success(.mayHaveBeenRemoved(round)): self = .mayHaveBeenRemoved
        case .success(let other): self = .recordNamesOther(other)
        case .failure(let error): self = .unreadable(error)
        }
    }
}

/// Why a temporary board's folder did not go to the Trash.
public enum TrashFailure: Error, Equatable, Sendable {
    /// The store did not give the folder, for this reason.
    case refused(DraftStoreError)
    /// The Finder did not move the folder at `path`, for `reason`.
    case notMoved(path: String, reason: String)
}

/// A round committed to a temporary board, with the thumbnail files that could not be written: the
/// round stands, and is not to be added again.
public struct AddedRound: Equatable, Sendable {
    /// The board as the add left it.
    public let board: Board
    public let round: Round
    /// Whether the drop had put the round there before: this add wrote nothing.
    public let wasThere: Bool
    public let thumbnailWarnings: [ThumbnailWarning]

    public init(board: Board, round: Round, wasThere: Bool = false, thumbnailWarnings: [ThumbnailWarning]) {
        self.board = board
        self.round = round
        self.wasThere = wasThere
        self.thumbnailWarnings = thumbnailWarnings
    }

    public init(_ added: RoundAdded) {
        self.init(board: added.board, round: added.round, wasThere: added.wasThere, thumbnailWarnings: added.thumbnailFailures.map {
            ThumbnailWarning(image: $0.image, error: $0.error)
        })
    }

    /// What this add put on the board, as it was then; nil when it wrote nothing.
    var pieces: SheetPieces? { wasThere ? nil : SheetPieces(round: round.id, on: board) }
}

/// A thumbnail file not written for `image`, and why: opening the board decodes the image instead.
public struct ThumbnailWarning: Equatable, Sendable {
    public let image: ImageRef
    public let error: TackError

    public init(image: ImageRef, error: TackError) {
        self.image = image
        self.error = error
    }
}

/// Why a save or a copy did not happen: the board stays temporary, where it was.
public enum SaveFailure: Error, Equatable, Sendable {
    /// Something is at `path` already, and stays.
    case collision(path: String)
    /// `destination` is inside `container`, a board or the folder of temporary boards, where no
    /// board goes.
    case unsafePlacement(destination: String, container: String)
    /// `destination` is on another volume, where a save cannot move the board: Save As can copy it.
    case otherVolume(destination: String)
    /// The board holds no round, as a crash during its first drop leaves one: there is nothing on it
    /// to save.
    case emptyBoard
    /// Any other failure, as the store gave it.
    case failed(DraftStoreError)

    public init(_ error: DraftStoreError) {
        switch error {
        case .tack(.boardExists(let path)): self = .collision(path: path)
        case .destinationInside(let destination, let container): self = .unsafePlacement(destination: destination, container: container)
        case .otherVolume(_, let destination): self = .otherVolume(destination: destination)
        case .tack, .inUse, .destinationFolderChanged, .copyRefused, .notADraft, .notAddedAgain, .leftBehind: self = .failed(error)
        }
    }
}

/// What the app is to do once a session's state changed, in order.
public enum SessionEffect: Equatable, Sendable {
    /// Run this write off the main thread, then complete it.
    case run(DraftOperation)
    /// Ask this question on its board's window: the one sheet shown. Its answer names it.
    case prompt(CloseQuestion)
    /// Close this question's sheet: nothing waits on its answer, and an answer to it changes nothing.
    case withdraw(CloseQuestion)
    /// Close this board's window: nothing is left to ask about it.
    case closeWindow(DraftID)
    /// Answer the quit: true to quit, false to stay. Given once for each quit.
    case replyToQuit(Bool)
    case added(DraftID, AddedRound)
    /// The add's error, as the store gave it, and whether its drop committed: only a drop that did
    /// not is added again, and only as the same drop.
    case addFailed(DraftID, DraftStoreError, DropCommit)
    /// What an add that failed put on the board all the same, just after its `addFailed`.
    case kept(DraftID, SheetPieces)
    /// The board moved to `DraftSaved.board` and the draft is retired. `DraftSaved.folderLeft`
    /// names what stayed of its folder.
    case saved(DraftID, DraftSaved)
    case saveFailed(DraftID, SaveFailure)
    /// A copy, to open in a window of its own: the original stays temporary, its window as it is.
    case copied(DraftID, BoardCopied)
    case copyFailed(DraftID, SaveFailure)
    /// The draft's folder is in the Trash and the draft is retired: its window closes.
    case trashed(DraftID)
    /// The draft stays open, as it was, and its close and the quit wait no more: just after, a
    /// question open that only the quit asked is withdrawn, and a quit waiting is answered no.
    case trashFailed(DraftID, TrashFailure)
}

/// The temporary boards this process holds, the one write that may run on each, and what closing a
/// window or quitting waits on. Pure: it runs no write itself, and takes each one's outcome from the
/// caller, as `DraftOperation.perform` gave it. One session holds a process's temporary boards: it
/// cannot be copied, so no second copy of its state starts writes of its own.
///
/// A close or a quit asks "Save this temporary board?" about one board at a time, in the order the
/// boards were registered, once no write runs on it. While a move to the Trash runs, a quit asks
/// about no board only the quit waits on: the move failing stops the quit. Only a save or a move
/// to the Trash settles a board; after a failed save, or a copy, it is asked about again, and a
/// failed move to the Trash stops its close and the quit, as Cancel does, and withdraws a question
/// open that only the quit asked: a question a close waits on stays open for that close. A quit is
/// answered once: no when a question or the quit itself is cancelled, when a move to the Trash fails or
/// when the app stops it, yes once no board is left.
public struct DraftSession: ~Copyable, Sendable {
    private struct Held: Sendable {
        let draft: Draft
        var running: DraftOperation?
    }

    private var order: [DraftID] = []
    private var held: [DraftID: Held] = [:]
    private var retired: [DraftID: Retirement] = [:]
    /// The boards whose window close waits on a question.
    private var closing: Set<DraftID> = []
    /// Whether a quit waits on the questions about every board.
    private var quitting = false
    /// The question open, on one board, which its close or the quit waits on.
    private var asking: CloseQuestion?

    public init() {}

    /// Holds `draft`, made or reopened, until it is saved or goes to the Trash.
    public mutating func register(_ draft: Draft) -> [SessionEffect] {
        precondition(held[draft.id] == nil && retired[draft.id] == nil, "temporary board \(draft.id) is registered already")
        order.append(draft.id)
        held[draft.id] = Held(draft: draft)
        return advance()
    }

    /// Starts `work` on the temporary board `id` unless a write runs on it, its question is open, or
    /// it is retired.
    public mutating func begin(_ work: DraftWork, on id: DraftID) -> WorkStart {
        if let retirement = retired[id] { return .retired(retirement) }
        guard let board = held[id] else { preconditionFailure("temporary board \(id) was never registered") }
        if asking?.draft == id { return .deciding }
        if let running = board.running { return .busy(running.work.kind) }
        let operation = DraftOperation(id: OperationID(), draft: board.draft, work: work)
        held[id]?.running = operation
        return .run(operation)
    }

    /// The drops being added to boards.
    var adding: [Drop] {
        held.values.compactMap { board in
            switch board.running?.work {
            case .add(let drop), .addAgain(let drop): drop
            case .save, .copy, .trash, nil: nil
            }
        }
    }

    /// Ends the operation `completed` ran with what came of it, when it is the one running on its
    /// board: a completion of an operation that ended already, or that another session started, or
    /// of an operation performed again, changes nothing and gives no effect.
    public mutating func complete(_ completed: CompletedOperation) -> [SessionEffect] {
        let operation = completed.operation
        let outcome = completed.outcome
        let id = operation.draft.id
        if case .performedAlready = outcome { return [] }
        guard held[id]?.running == operation else { return [] }
        held[id]?.running = nil
        let effects: [SessionEffect]
        switch (operation.work, outcome) {
        case (.add, .added(let added)), (.addAgain, .added(let added)):
            effects = [.added(id, AddedRound(added))]
        case (.add, .addFailed(let error, let commit, let pieces)), (.addAgain, .addFailed(let error, let commit, let pieces)):
            effects = [.addFailed(id, error, commit)] + (pieces.map { [.kept(id, $0)] } ?? [])
        case (.save, .saved(.success(let saved))):
            let closes = closing.contains(id)
            retire(id, as: .saved(board: saved.board))
            effects = closes ? [.saved(id, saved), .closeWindow(id)] : [.saved(id, saved)]
        case (.save, .saved(.failure(let failure))):
            effects = [.saveFailed(id, failure)]
        case (.copy, .copied(.success(let copied))):
            effects = [.copied(id, copied)]
        case (.copy, .copied(.failure(let error))):
            effects = [.copyFailed(id, SaveFailure(error))]
        case (.trash, .trashed(.success)):
            retire(id, as: .trashed)
            effects = [.trashed(id)]
        case (.trash, .trashed(.failure(let failure))):
            effects = [.trashFailed(id, failure)] + stopClosing(id)
        case (.add, _), (.addAgain, _), (.save, _), (.copy, _), (.trash, _):
            preconditionFailure("\(outcome) does not answer \(operation.work) on temporary board \(id)")
        }
        return effects + advance()
    }

    /// The window of the temporary board `id` is closing: it closes once the board is settled, or
    /// at once when the board was saved or went to the Trash already. Asking again while the close
    /// waits gives nothing more.
    public mutating func requestClose(_ id: DraftID) -> [SessionEffect] {
        if retired[id] != nil { return [.closeWindow(id)] }
        precondition(held[id] != nil, "temporary board \(id) was never registered")
        closing.insert(id)
        return advance()
    }

    /// The app is to quit once every temporary board is settled. Asking again while the quit waits
    /// gives nothing more.
    public mutating func requestQuit() -> [SessionEffect] {
        quitting = true
        return advance()
    }

    /// The quit waiting is cancelled, as from what the app shows while the quit waits on a write with
    /// no question open: it is answered no, once. Writes running go on, and closes asked for still
    /// wait. With a question open, its Cancel is what cancels the quit, and this gives nothing; with no
    /// quit waiting, it gives nothing too.
    public mutating func cancelQuit() -> [SessionEffect] {
        guard quitting, asking == nil else { return [] }
        quitting = false
        return [.replyToQuit(false)] + advance()
    }

    /// The quit waiting stops, as a failed move to the Trash stops it: a question open that only the quit
    /// asked is withdrawn, the quit is answered no, once, and a close asked for still waits. With no quit
    /// waiting, it gives nothing.
    public mutating func stopQuit() -> [SessionEffect] {
        endQuit() + advance()
    }

    /// Takes the answer to `question` when it is the question open; an answer to one not open, also
    /// an earlier question about the same board, changes nothing.
    public mutating func answer(_ answer: CloseAnswer, to question: CloseQuestion) -> [SessionEffect] {
        guard asking == question else { return [] }
        let id = question.draft
        asking = nil
        let work: DraftWork
        switch answer {
        case .cancel:
            return stopClosing(id) + advance()
        case .save(let destination): work = .save(to: destination)
        case .copy(let destination): work = .copy(to: destination)
        case .trash: work = .trash
        }
        // A board is asked about only while no write runs on it, and no write starts while it is.
        guard case .run(let operation) = begin(work, on: id) else { preconditionFailure("temporary board \(id) was busy while asked about") }
        return [.run(operation)] + advance()
    }

    /// Asks about the first board, in registration order, that a close or the quit waits on, once
    /// no question is open and no write runs on it, and, while a move to the Trash runs on any board,
    /// only when the board's own close waits on it; answers the quit yes once no board is left.
    /// Every change of state ends here, so calling it again without one gives nothing.
    private mutating func advance() -> [SessionEffect] {
        guard asking == nil else { return [] }
        guard let next = order.first(where: { quitting || closing.contains($0) }) else {
            guard quitting else { return [] }
            quitting = false
            return [.replyToQuit(true)]
        }
        guard held[next]?.running == nil else { return [] }
        // A move to the Trash that fails stops the quit, and would withdraw a question only the quit
        // asked.
        if !closing.contains(next), held.values.contains(where: { $0.running?.work == .trash }) { return [] }
        let question = CloseQuestion(draft: next)
        asking = question
        return [.prompt(question)]
    }

    /// The close of `id` and the quit, when they wait, wait no more: a question open that only the
    /// quit asked is withdrawn, then the quit is answered no. A question a close waits on stays open.
    private mutating func stopClosing(_ id: DraftID) -> [SessionEffect] {
        closing.remove(id)
        return endQuit()
    }

    /// The quit, when it waits, waits no more, as `stopQuit` says.
    private mutating func endQuit() -> [SessionEffect] {
        guard quitting else { return [] }
        quitting = false
        guard let question = asking, !closing.contains(question.draft) else { return [.replyToQuit(false)] }
        asking = nil
        return [.withdraw(question), .replyToQuit(false)]
    }

    private mutating func retire(_ id: DraftID, as retirement: Retirement) {
        held[id] = nil
        order.removeAll { $0 == id }
        closing.remove(id)
        retired[id] = retirement
    }
}
