import Foundation
import Synchronization
import TackCore

/// What the app does about a drop whose add failed, beside saying why it failed.
public enum FailedAddStep: Equatable, Sendable {
    /// The drop's round is on the board: read the board again.
    case readAgain
    /// The drop's round never was on the board: offer to add the same drop again.
    case offerRetry
    /// The drop's round may have been on the board and removed: have the board looked at, and do not add the drop
    /// again.
    case checkBoard
    /// What came of the drop is unknown: leave the board as it is, and do not add the drop again.
    case nothing
}

extension DropCommit {
    public var next: FailedAddStep {
        switch self {
        case .committed: .readAgain
        case .notCommitted: .offerRetry
        case .mayHaveBeenRemoved: .checkBoard
        case .recordNamesOther, .unreadable: .nothing
        }
    }
}

/// Why a temporary board asked for did not open.
public enum OpeningRefusal: Error, Equatable, Sendable {
    /// The store did not make the board, or not its first round: its error names what it left.
    case notMade(DraftStoreError)
    /// The board is not one to reopen, for this reason.
    case notReopened(DropRefusal)
    /// Another copy of Tack holds the board.
    case busy(DraftID)
    /// This process saved the board or moved it to the Trash: its id is not held again, also when a
    /// folder of that name is back in the store.
    case retired(DraftID, Retirement)
    /// The app is about to quit: no temporary board is made or reopened until the quit is answered no.
    case quitting
}

/// A temporary board to make or to reopen. The app performs it off the main thread, then gives what
/// came of it to `DraftRouting.opened`.
public final class DraftOpening: Equatable, Sendable {
    fileprivate enum Work: Equatable, Sendable {
        /// Make a board whose first round holds these images, one row in this order.
        case make([ImportRequest])
        /// Reopen this board, which no process holds.
        case reopen(DraftID)
    }

    fileprivate let work: Work
    private let store: DraftStore
    private let performed = Mutex(false)

    fileprivate init(_ work: Work, in store: DraftStore) {
        self.work = work
        self.store = store
    }

    public static func == (left: DraftOpening, right: DraftOpening) -> Bool { left === right }

    /// Makes or reopens the board, here: it blocks on the board's files, so runs off the main thread.
    /// Performed again, also while it runs, it touches nothing, and what it gives opens nothing.
    public func perform() -> CompletedOpening {
        let first = performed.withLock { performed in
            defer { performed = true }
            return !performed
        }
        guard first else { return CompletedOpening(opening: self, outcome: nil) }
        return CompletedOpening(opening: self, outcome: Result { () throws(OpeningRefusal) in
            switch work {
            case .make(let images): try make(images)
            case .reopen(let id): try reopen(id)
            }
        })
    }

    private func make(_ images: [ImportRequest]) throws(OpeningRefusal) -> OpenedDraft {
        do throws(DraftStoreError) {
            let made = try store.createDraft(images)
            return OpenedDraft(draft: made.draft, first: AddedRound(made.added))
        } catch {
            throw .notMade(error)
        }
    }

    /// Takes the board's lease and checks the board under it, as BoardIntake does under one it lets go.
    private func reopen(_ id: DraftID) throws(OpeningRefusal) -> OpenedDraft {
        let draft: Draft
        let lastDrop: LastDrop?
        do throws(DraftStoreError) {
            draft = try store.openDraft(id)
            lastDrop = try draft.lastDrop()
        } catch {
            if case .inUse = error { throw .busy(id) }
            throw .notReopened(.temporaryBoard(error))
        }
        let path = draft.boardURL.filePath
        let board: Board
        do throws(TackError) {
            board = try BoardFolder.open(at: draft.boardURL).read()
        } catch {
            throw .notReopened(.board(error))
        }
        // A board at revision 0 never committed a round.
        guard board.revision != Revision(0) else { throw .notReopened(.emptyTemporaryBoard(path: path)) }
        // A record naming no drop never named the board, which tack add may have added rounds to.
        guard lastDrop != nil else { throw .notReopened(.unrecordedTemporaryBoard(path: path)) }
        return OpenedDraft(draft: draft, first: nil)
    }
}

/// A temporary board this process may hold, under the lease `draft` keeps. Only `DraftOpening.perform`
/// makes one, so none is a board whose record names no drop.
private struct OpenedDraft: Sendable {
    let draft: Draft
    /// The round the board was made with; nil for a board reopened.
    let first: AddedRound?
}

/// An opening and what came of it. Only `DraftOpening.perform` makes one.
public struct CompletedOpening: Sendable {
    public let opening: DraftOpening
    /// Nil when the opening had been performed already.
    fileprivate let outcome: Result<OpenedDraft, OpeningRefusal>?
}

/// What the app is to do about temporary boards once DraftRouting's state changed, in order.
public enum DraftEffect: Equatable, Sendable {
    /// Make or reopen a board off the main thread, then give what came of it to `opened`.
    case open(DraftOpening)
    /// Open a window for this board, held now, read by the watcher `watch(of:)` gives; `first` is the
    /// round it was made with, nil when it was reopened.
    case opened(DraftID, first: AddedRound?)
    /// Show the window of this board, which this process holds, and read the board again under the
    /// watcher `watch(of:)` gives now.
    case show(DraftID)
    /// Say why the board asked for did not open.
    case refused(OpeningRefusal)
    /// Do what the session asks for now that it holds the board.
    case session(SessionEffect)
}

/// A change made by hand in a window and being written to its board, or made ready for that.
enum HandWrite: Equatable, Sendable {
    /// To the sheets themselves.
    case sheets(SheetWrite)
    /// To what is on one.
    case edit(EditWrite)
    /// The Open comments of a saved board, sent as one batch.
    case send(SendWrite)
    /// Images dropped on the window of a saved board.
    case round(RoundWrite)
    /// An image pasted, which a file is made of before it is written to a board.
    case paste(PastedImage)

    var window: WindowID {
        switch self {
        case .sheets(let write): write.window
        case .edit(let write): write.window
        case .send(let write): write.window
        case .round(let write): write.window
        case .paste(let paste): paste.window
        }
    }
}

/// What asking to quit gives.
public enum QuitStart: Equatable, Sendable {
    /// Quit now: no temporary board is left to settle.
    case now
    /// The quit waits, after these effects: one `.replyToQuit` answers it later.
    case later([SessionEffect])
}

/// The temporary boards this process holds: the app asks it before it makes, reopens or changes one. It
/// alone takes a board into its DraftSession. It runs nothing itself: the app does what it gives, in
/// order. It cannot be copied, since a process has one session.
public struct DraftRouting: ~Copyable, Sendable {
    private let store: DraftStore
    private var session = DraftSession()
    private var held: Set<DraftID> = []
    /// The boards this process held and saved or moved to the Trash, for as long as it runs.
    public private(set) var retired: [DraftID: Retirement] = [:]
    /// Each held board's window, by the watcher that reads its board for it.
    private var windows: [DraftID: WatchGeneration] = [:]
    /// The write let start on each board that the app has not taken to perform yet.
    private var waiting: [DraftID: OperationID] = [:]
    /// The kind of the write let start on each board, until what came of it is given.
    private(set) var writes: [DraftID: DraftWork.Kind] = [:]
    /// The last drop on each board whose add failed and that may be added again.
    private var retries: [DraftID: Drop] = [:]
    /// The boards whose window close waits on a question, or on a write its answer started.
    private var closing: Set<DraftID> = []
    /// The question open, whose sheet, or a panel it led to, is on screen once the app did the effects
    /// given so far.
    public private(set) var question: CloseQuestion?
    private var quit = Quit.none
    /// The openings asked for whose outcome was not given yet.
    private var openings: [DraftOpening] = []
    /// The copies of saved boards being made.
    private(set) var copies: [SavedCopy] = []
    /// The PNGs of boards being written.
    private(set) var pictures: [BoardPicture] = []
    /// What is being written to boards, saved or temporary, for changes made by hand: one at a time for a window.
    private(set) var handWrites: [HandWrite] = []
    /// The boards a crash left, not held here, that recovery is moving to the Trash.
    private(set) var trashing: Set<DraftID> = []

    /// The quit asked for, until the app told AppKit it was answered no.
    private enum Quit: Equatable {
        case none
        /// It waits on a question, a write, an opening, a copy of a saved board, a PNG of a board, a change made by hand to
        /// a board or recovery's move to the Trash.
        case waiting
        /// It is answered, yes when true, and AppKit has not been told yet.
        case answered(Bool)
        /// It was answered yes, and AppKit was told: the app is going.
        case approved
    }

    public init(store: DraftStore) {
        self.store = store
    }

    /// The temporary boards a path may lead to, for a lookup to take off the main thread.
    public var drafts: DraftOwnership { DraftOwnership(store: store, held: held) }

    /// The board of the temporary board `id`, where the store puts it.
    func boardURL(of id: DraftID) -> URL {
        store.root.appending(path: id.rawValue, directoryHint: .isDirectory)
            .appending(path: DraftStore.boardName, directoryHint: .isDirectory)
    }

    /// The files of the images that a board is being made of, that are being added to one, or that are offered to add again.
    var sources: Set<URL> {
        let made = openings.flatMap { opening in
            if case .make(let images) = opening.work { images } else { [ImportRequest]() }
        }
        let rounds = handWrites.compactMap { if case .round(let write) = $0 { write.drop } else { nil } }
        return Set((made + (session.adding + retries.values + rounds).flatMap(\.images)).map(\.source))
    }

    /// Whether what came of `opening` is still to be given to `opened`.
    func isOpening(_ opening: DraftOpening) -> Bool { openings.contains(opening) }

    /// Makes a temporary board whose first round holds `images`, one row in this order. `quitWaits` when they are of a change
    /// made by hand that a quit waits for: it then waits for the board too.
    public mutating func start(_ images: [ImportRequest], quitWaits: Bool = false) -> [DraftEffect] {
        [open(.make(images), quitWaits: quitWaits)]
    }

    /// Reopens the temporary board `id`, which a URL event, an offer or recovery's Reopen leads to: one
    /// held already shows its window, and one this process saved or moved to the Trash is refused.
    public mutating func reopen(_ id: DraftID) -> [DraftEffect] {
        answer(for: id) ?? [open(.reopen(id))]
    }

    /// What asking for the board `id` gives when this process holds it, or held it; nil when it may be
    /// reopened.
    private mutating func answer(for id: DraftID) -> [DraftEffect]? {
        if held.contains(id) {
            windows[id] = WatchGeneration()
            return [.show(id)]
        }
        return retired[id].map { [.refused(.retired(id, $0))] }
    }

    private mutating func open(_ work: DraftOpening.Work, quitWaits: Bool = false) -> DraftEffect {
        guard quit == .none || quitWaits else { return .refused(.quitting) }
        let opening = DraftOpening(work, in: store)
        openings.append(opening)
        return .open(opening)
    }

    /// What came of an opening: the board, checked under the lease it keeps, is held from now on, and a
    /// quit waiting goes on to it. A board that could not be made stops that quit: its error, given first,
    /// says what is left of it. An outcome given again, or of an opening performed again, gives nothing.
    public mutating func opened(_ completed: CompletedOpening) -> [DraftEffect] {
        guard let outcome = completed.outcome, let asked = openings.firstIndex(of: completed.opening) else { return [] }
        openings.remove(at: asked)
        let effects = take(outcome, of: completed.opening)
        guard quit == .waiting else { return effects }
        if case .failure(.notMade) = outcome { return effects + noToQuit(session.stopQuit()).map(DraftEffect.session) }
        return effects + askToQuit().map(DraftEffect.session)
    }

    private mutating func take(_ outcome: Result<OpenedDraft, OpeningRefusal>, of opening: DraftOpening) -> [DraftEffect] {
        // Another request for the board may have been answered, and the board retired, since this one.
        if case .reopen(let id) = opening.work, let answer = answer(for: id) { return answer }
        switch outcome {
        case .success(let opened):
            let id = opened.draft.id
            held.insert(id)
            windows[id] = WatchGeneration()
            return [.opened(id, first: opened.first)] + record(session.register(opened.draft)).map(DraftEffect.session)
        case .failure(.busy(let id)) where openings.contains(where: { $0.work == .reopen(id) }):
            // The other opening asked for here may be what holds the lease: what comes of it answers both.
            return []
        case .failure(let refusal):
            return [.refused(refusal)]
        }
    }

    /// The watcher that reads the board `id` for its window now, another each time the window opens or
    /// shows again: a reading of any other is dropped. Nil for a board with no window, and for one saved
    /// or moved to the Trash, whose readings are dropped from then on.
    public func watch(of id: DraftID) -> WatchGeneration? { held.contains(id) ? windows[id] : nil }

    /// Has the board `id`, held here, read again for its window, by another watcher.
    mutating func readAgain(_ id: DraftID) -> WatchGeneration {
        precondition(held.contains(id), "temporary board \(id) is not held")
        let watch = WatchGeneration()
        windows[id] = watch
        return watch
    }

    /// Whether a save runs: until what came of it is given, the board it moves may be at either of two
    /// paths.
    var isSaving: Bool { writes.values.contains(.saving) }

    /// Starts `work` on the temporary board `id`, held now or before, as `DraftSession.begin` does.
    public mutating func begin(_ work: DraftWork, on id: DraftID) -> WorkStart {
        let start = session.begin(work, on: id)
        if case .run(let operation) = start { record(operation) }
        return start
    }

    private mutating func record(_ started: DraftOperation) {
        waiting[started.draft.id] = started.id
        writes[started.draft.id] = started.work.kind
    }

    /// Whether the app is to perform `operation`, a write let start: yes once, so one given twice is
    /// performed once.
    public mutating func dispatch(_ operation: DraftOperation) -> Bool {
        guard waiting[operation.draft.id] == operation.id else { return false }
        waiting[operation.draft.id] = nil
        return true
    }

    /// The window of the board `id` is closing, as `DraftSession.requestClose` takes it: a window closed
    /// already closes no more.
    public mutating func close(_ id: DraftID) -> [SessionEffect] {
        if retired[id] != nil, windows[id] == nil { return [] }
        if held.contains(id) { closing.insert(id) }
        return record(session.requestClose(id))
    }

    /// Whether a close of the board `id`, or the quit, waits and may ask about the board yet.
    func awaitsQuestion(_ id: DraftID) -> Bool {
        held.contains(id) && (closing.contains(id) || quit == .waiting)
    }

    /// Takes the answer to `question`, as `DraftSession.answer` does, from its sheet or a panel the sheet
    /// led to, which closes with it.
    public mutating func answer(_ answer: CloseAnswer, to question: CloseQuestion) -> [SessionEffect] {
        let cancels = self.question == question && answer == .cancel
        if self.question == question { self.question = nil }
        if cancels { closing.remove(question.draft) }
        let effects = session.answer(answer, to: question)
        return record(cancels ? stoppingQuit(effects, after: 0) : effects)
    }

    /// `effects` of what stops a quit, with the answer no to the one waiting after the first `leading` of them: the session
    /// gives it itself, unless the quit waits for a change made by hand to a board and the session has not heard of it.
    private func stoppingQuit(_ effects: [SessionEffect], after leading: Int) -> [SessionEffect] {
        guard quit == .waiting, !effects.contains(.replyToQuit(false)) else { return effects }
        return effects.prefix(leading) + [.replyToQuit(false)] + effects.dropFirst(leading)
    }

    /// Ends a write with what came of it, as `DraftSession.complete` does. A failed add whose drop is
    /// known not to have committed leaves the drop to `retryOffer(for:)`.
    public mutating func complete(_ completed: CompletedOperation) -> [SessionEffect] {
        let effects = session.complete(completed)
        for case .addFailed(let id, _, let commit) in effects {
            switch completed.operation.work {
            case .add(let drop), .addAgain(let drop): retries[id] = commit.next == .offerRetry ? drop : nil
            case .save, .copy, .trash: preconditionFailure("only an add fails as one, not \(completed.operation.work)")
            }
        }
        if case .trashFailed = effects.first { return record(stoppingQuit(effects, after: 1)) }
        return record(effects)
    }

    /// The drop to offer to add to the board `id` again, under the round it had, or nil.
    public func retryOffer(for id: DraftID) -> Drop? { retries[id] }

    /// Adds `drop` to the board `id` again, when it is the drop offered; nil otherwise, as when asked
    /// twice.
    public mutating func retry(_ drop: Drop, on id: DraftID) -> WorkStart? {
        guard retries[id] == drop else { return nil }
        let start = begin(.addAgain(drop), on: id)
        if case .run = start { retries[id] = nil }
        return start
    }

    /// The app is asked to quit, as `DraftSession.requestQuit` takes it. Asked again before AppKit was
    /// told the answer to the quit, it is the same quit; asked again once AppKit was told yes, it is
    /// answered at once.
    public mutating func requestQuit() -> QuitStart {
        switch quit {
        case .none: break
        case .waiting, .answered: return .later([])
        case .approved: return .now
        }
        quit = .waiting
        let effects = askToQuit()
        guard effects != [.replyToQuit(true)] else {
            quit = .approved
            return .now
        }
        return .later(effects)
    }

    /// Has the session go on with the quit waiting. Its questions about the temporary boards come once no change made by
    /// hand is being written: a refused one stops the quit, and an answer can move a board.
    private mutating func askToQuit() -> [SessionEffect] {
        handWrites.isEmpty ? record(session.requestQuit()) : []
    }

    /// Whether a copy of a saved board, a PNG of a board or a change made by hand to a board starts now: none does once a
    /// quit was asked for.
    var startsCopies: Bool { quit == .none }

    /// Starts `copy`, of a saved board: a quit waits for it as it does for an opening. False when none starts.
    mutating func begin(_ copy: SavedCopy) -> Bool {
        guard startsCopies else { return false }
        copies.append(copy)
        return true
    }

    /// `copy` ended, made or not: a quit waiting goes on once it is made, and is answered no when it is not.
    /// Nil when it ended already.
    mutating func ended(_ copy: SavedCopy, made: Bool) -> [SessionEffect]? {
        guard let started = copies.firstIndex(of: copy) else { return nil }
        copies.remove(at: started)
        return goOnQuitting(made)
    }

    /// Starts `picture`, of a board: a quit waits for it as it does for a copy. False when none starts.
    mutating func begin(_ picture: BoardPicture) -> Bool {
        guard startsCopies else { return false }
        pictures.append(picture)
        return true
    }

    /// `picture` ended: a quit waiting goes on, or is answered no when `stopsQuit`. Nil when it ended already.
    mutating func ended(_ picture: BoardPicture, stopsQuit: Bool) -> [SessionEffect]? {
        guard let started = pictures.firstIndex(of: picture) else { return nil }
        pictures.remove(at: started)
        return goOnQuitting(!stopsQuit)
    }

    /// Starts `write`, of a change made by hand, for a window with no other under way: a quit waits for it as it does for a
    /// copy.
    mutating func begin(_ write: HandWrite) {
        precondition(startsCopies && !handWrites.contains { $0.window == write.window }, "window \(write.window) changes nothing by hand now")
        handWrites.append(write)
    }

    /// `write` ended, made or not, as `ended` takes a copy. `next` then starts, for the same window, also with a quit
    /// waiting, which waits for that one too. Nil when it ended already.
    mutating func ended(_ write: HandWrite, made: Bool, next: HandWrite?) -> [SessionEffect]? {
        guard let started = handWrites.firstIndex(of: write) else { return nil }
        handWrites.remove(at: started)
        if let next { handWrites.append(next) }
        return goOnQuitting(made)
    }

    /// Starts recovery's move of the board `id`, not held here, to the Trash: a quit waits for it as it does
    /// for a copy.
    mutating func beginTrashing(_ id: DraftID) {
        trashing.insert(id)
    }

    /// Recovery's move of the board `id` to the Trash ended, made or not, as `ended` takes a copy. Nil when it
    /// ended already.
    mutating func endedTrashing(_ id: DraftID, made: Bool) -> [SessionEffect]? {
        guard trashing.remove(id) != nil else { return nil }
        return goOnQuitting(made)
    }

    /// Has a quit waiting go on once something it waits on ended, and answers it no when `goesOn` is false.
    private mutating func goOnQuitting(_ goesOn: Bool) -> [SessionEffect] {
        guard quit == .waiting else { return [] }
        return goesOn ? askToQuit() : noToQuit(session.stopQuit())
    }

    /// Whether the app offers to cancel the quit by itself: only while it waits on work with no question open,
    /// whose own Cancel cancels it otherwise.
    public var offersCancelQuit: Bool { quit == .waiting && question == nil }

    /// Cancels the quit waiting on work, which goes on, as `DraftSession.cancelQuit` does: nothing while a
    /// question is open.
    public mutating func cancelQuit() -> [SessionEffect] {
        guard offersCancelQuit else { return [] }
        return noToQuit(session.cancelQuit())
    }

    /// Answers the quit waiting no, with what the session gave as its own wait for the quit ended:
    /// nothing when the quit waits on no board held, as the session then answered it already.
    private mutating func noToQuit(_ effects: [SessionEffect]) -> [SessionEffect] {
        record(effects.isEmpty ? [.replyToQuit(false)] : effects)
    }

    /// The app told AppKit the answer `.replyToQuit` gave.
    public mutating func quitReplied() {
        guard case .answered(let quits) = quit else { preconditionFailure("no answer to a quit waits to be told") }
        quit = quits ? .approved : .none
    }

    /// Records what the session's effects, in their order, change here, and gives them on to the app. The
    /// session knows no board still being made or reopened, no copy of a saved board, no PNG of a board and no move
    /// to the Trash from recovery: while there is one, its yes to the quit is not given on, and the end of each asks
    /// it again.
    private mutating func record(_ effects: [SessionEffect]) -> [SessionEffect] {
        let settled = openings.isEmpty && copies.isEmpty && pictures.isEmpty && trashing.isEmpty
        let given = settled ? effects : effects.filter { $0 != .replyToQuit(true) }
        for effect in given {
            if let id = effect.ended { writes[id] = nil }
            switch effect {
            case .run(let operation): record(operation)
            case .saved(let id, let saved): retire(id, as: .saved(board: saved.board))
            case .trashed(let id):
                retire(id, as: .trashed)
                windows[id] = nil
            case .closeWindow(let id): windows[id] = nil
            case .prompt(let asked): question = asked
            case .withdraw(let withdrawn): if question == withdrawn { question = nil }
            case .replyToQuit(let quits): quit = .answered(quits)
            case .added(let id, let added): if retries[id]?.round == added.round.id { retries[id] = nil }
            case .trashFailed(let id, _): closing.remove(id)
            case .addFailed, .kept, .saveFailed, .copied, .copyFailed: break
            }
        }
        return given
    }

    private mutating func retire(_ id: DraftID, as retirement: Retirement) {
        held.remove(id)
        closing.remove(id)
        retries[id] = nil
        retired[id] = retirement
    }
}

extension SessionEffect {
    /// The board whose write this is what came of, or nil.
    fileprivate var ended: DraftID? {
        switch self {
        case .added(let id, _), .addFailed(let id, _, _), .saved(let id, _), .saveFailed(let id, _), .copied(let id, _),
             .copyFailed(let id, _), .trashed(let id), .trashFailed(let id, _): id
        case .kept, .run, .prompt, .withdraw, .closeWindow, .replyToQuit: nil
        }
    }
}
