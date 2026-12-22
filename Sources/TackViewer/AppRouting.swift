import Foundation
import TackCore

/// What the app is to do once AppRouting's state changed, in order.
public enum AppEffect: Equatable, Sendable {
    /// Do this to a window, or look this request up. `.draft` and `.offerRecovery` are never given: AppRouting
    /// takes them.
    case window(WindowEffect)
    /// Make or reopen a temporary board on the queue that looks requests up, then give what came of it
    /// to `opened`.
    case open(DraftOpening)
    /// Perform this write on the queue of writes, then give what came of it to `completed`.
    case write(DraftOperation)
    /// Make this copy of a saved board on the queue of writes, then give what came of it to `copied`.
    case copy(SavedCopy)
    /// Write this PNG of a board on the queue of writes, then give what came of it to `pictured`.
    case picture(BoardPicture)
    /// Offer the PNG at this URL, in the folder made for it, to the services that can share it: over the window's
    /// share button when `fromControls`. The folder goes at once when the person cancels or the service fails, and
    /// the reason a service failed for goes to `notShared`.
    case offer(URL, in: ShareFolder, on: WindowID, fromControls: Bool)
    /// Ask this question on the window's sheet, the one sheet that asks one, saying what `after` says: the
    /// save or the copy that just failed. Its answer goes to `answer`, which names it.
    case ask(CloseQuestion, on: WindowID, after: WindowNews?)
    /// Close this question's sheet, or the panel it led to, without an answer.
    case withdraw(CloseQuestion)
    /// Tell AppKit the answer to the quit, then call `quitReplied`.
    case replyToQuit(Bool)
    /// Make this scan on the queue that looks requests up, then give what it found to `recovered`.
    case scan(RecoveryScan)
    /// Show what `recovery` gives in the recovery window, key when `key`.
    case showRecovery(key: Bool)
    /// Show the item at this URL in the Finder.
    case reveal(URL)
    /// Ask whether to move this entry's folder to the Trash, over the recovery window, then call `trash` once
    /// it is confirmed.
    case confirmTrash(RecoveryEntry)
    /// Make this move on the queue that looks requests up, then give what came of it to `trashed`.
    case trash(RecoveryTrash)
}

/// What asking to close a window or to quit gives.
public enum Ending: Equatable, Sendable {
    /// Close or quit now: nothing is left to settle.
    case now
    /// It waits, after these effects.
    case later([AppEffect])
}

/// A copy of a saved board to make for its window's Save As. The app makes it off the main thread, then
/// gives what came of it to `AppRouting.copied`.
public final class SavedCopy: Equatable, Sendable {
    fileprivate let window: WindowID
    private let source: URL
    private let destination: ConfirmedDestination
    private let store: DraftStore

    fileprivate init(of source: URL, to destination: ConfirmedDestination, from window: WindowID, store: DraftStore) {
        self.window = window
        self.source = source
        self.destination = destination
        self.store = store
    }

    public static func == (left: SavedCopy, right: SavedCopy) -> Bool { left === right }

    /// Makes the copy, here: it blocks on the board's files, so runs off the main thread.
    public func perform() -> CompletedCopy {
        CompletedCopy(copy: self, outcome: Result { () throws(DraftStoreError) in
            try store.copyBoard(at: source, to: destination)
        }.mapError(SaveFailure.init))
    }
}

/// A copy of a saved board and what came of it. Only `SavedCopy.perform` makes one.
public struct CompletedCopy: Sendable {
    fileprivate let copy: SavedCopy
    fileprivate let outcome: Result<BoardCopied, SaveFailure>
}

/// What the app does about each event: a launch, a URL event, a pick or a drop, and what came of the
/// work these led to. It alone gives what a request leads to from the windows, `WindowRouting`, to the
/// temporary boards, `DraftRouting`, and what came of a temporary board to its window. Pure: the app does
/// what it gives, in order, and gives back what came of each lookup, opening and write. It cannot be
/// copied, since a process holds its temporary boards once.
public struct AppRouting: ~Copyable, Sendable {
    private var windowRouting: WindowRouting
    private(set) var draftRouting: DraftRouting
    /// The request each temporary board being made or reopened is for.
    private var openings: [(opening: DraftOpening, request: OpenRequest)] = []
    /// The requests made while a save runs, or looked up before it and answered while it runs, in the order
    /// they came: they are looked up once it ended, so that the board it moves is found where it is then.
    private var held: [OpenRequest] = []
    /// The requests being looked up when the last save ended: what a lookup found at a path may have moved
    /// since, so each that rests on one is looked up again.
    private var outdated: Set<OpenRequest> = []
    /// Why the last save or copy of a board failed, for as long as a close or the quit waits to ask about the
    /// board: its question says so.
    private var failures: [DraftID: WindowNews] = [:]
    private let store: DraftStore
    /// What the last scan found and no choice answered.
    private var found: [RecoveryEntry] = []
    private var recoveryMessage: String?
    /// The board of each request recovery's Reopen made.
    private var reopening: [OpenRequest: DraftID] = [:]

    public init(bench: Bool, store: DraftStore) {
        windowRouting = WindowRouting(bench: bench)
        draftRouting = DraftRouting(store: store)
        self.store = store
    }

    /// The windows open, in the order they opened.
    public var windows: [WindowID] { windowRouting.windows }

    /// The temporary boards a path may lead to, for a lookup to take off the main thread.
    public var drafts: DraftOwnership { draftRouting.drafts }

    /// Which of Save, Save As and zoom act on the key window `key`, as `WindowRouting.menu` takes it: a
    /// temporary board a write runs on is neither saved nor copied until the write ends, and no saved board is
    /// copied once a quit was asked for.
    public func menu(key: WindowID?) -> MenuEligibility {
        let menu = windowRouting.menu(key: key)
        let starts = key.flatMap { windowRouting.draft(in: $0) }.map { draftRouting.writes[$0] == nil } ?? draftRouting.startsCopies
        return MenuEligibility(save: menu.save && starts, saveAs: menu.saveAs && starts, zoom: menu.zoom)
    }

    /// Where the board of the window `window` is, for Copy Board Path and Reveal in Finder; nil for a window
    /// with no board, or no window.
    public func board(in window: WindowID?) -> URL? {
        guard let window else { return nil }
        if let id = windowRouting.draft(in: window) { return draftRouting.boardURL(of: id) }
        return windowRouting.savedBoard(in: window)
    }

    /// AppKit asks for an untitled window, as `WindowRouting.untitled` takes it.
    public mutating func untitled() -> [AppEffect] {
        given(windowRouting.untitled())
    }

    /// What the windows give, for the app: the offer a launch makes to recover temporary boards is a scan for
    /// them.
    private func given(_ effects: [WindowEffect]) -> [AppEffect] {
        effects.flatMap { $0 == .offerRecovery ? recover(asked: false) : [.window($0)] }
    }

    /// A URL event asks to open `url`, as `WindowRouting.request` takes it.
    public mutating func request(_ url: URL) -> [AppEffect] {
        lookUp(windowRouting.request(url))
    }

    /// The Dock icon was clicked, as `WindowRouting.reopen` takes it.
    public mutating func reopen(minimized: Set<WindowID>) -> [AppEffect] {
        windowRouting.reopen(minimized: minimized).map(AppEffect.window)
    }

    /// New Board, as `WindowRouting.newBoard` takes it.
    public mutating func newBoard(minimized: Set<WindowID>) -> [AppEffect] {
        windowRouting.newBoard(minimized: minimized).map(AppEffect.window)
    }

    /// What was picked in Tack, a board in the Open panel, from the window `window`, as
    /// `WindowRouting.pick` takes it. Nothing for a picker cancelled, whose offer is empty.
    public mutating func pick(_ offer: [OfferedItem], from window: WindowID?) -> [AppEffect] {
        guard !offer.isEmpty else { return [] }
        return lookUp(windowRouting.pick(offer, from: window))
    }

    /// The board at `board` was picked from the recent boards, as `WindowRouting.pickRecent` takes it.
    public mutating func pickRecent(_ board: URL, from window: WindowID?) -> [AppEffect] {
        lookUp(windowRouting.pickRecent(board, from: window))
    }

    /// `offer` was dropped on the window `window`.
    public mutating func drop(_ offer: [OfferedItem], on window: WindowID) -> [AppEffect] {
        lookUp(windowRouting.drop(offer, on: window))
    }

    /// Gives the app the lookups `effects` asks for, or holds them while a save runs.
    private mutating func lookUp(_ effects: [WindowEffect]) -> [AppEffect] {
        guard draftRouting.isSaving else { return effects.map(AppEffect.window) }
        for effect in effects {
            switch effect {
            case .resolve(let request, _), .lookUp(let request, _, _): held.append(request)
            default: preconditionFailure("\(effect) is no lookup")
            }
        }
        return []
    }

    /// Gives the app the lookups held, once no save runs.
    private mutating func lookUpHeld() -> [AppEffect] {
        guard !draftRouting.isSaving else { return [] }
        defer { held = [] }
        return held.compactMap { windowRouting.lookUp($0) }.map(AppEffect.window)
    }

    /// What a drag of `offer` over the window `window` shows.
    public func hint(for offer: [OfferedItem], over window: WindowID) -> DropHint {
        windowRouting.hint(for: offer, over: window)
    }

    /// What the request `request` leads to, looked up, as `WindowRouting.resolved` takes it.
    public mutating func resolved(_ request: OpenRequest, _ resolution: Resolution, active: Bool) -> [AppEffect] {
        let late = outdated.remove(request) != nil && resolution.restsOnPath
        if draftRouting.isSaving || late {
            if windowRouting.awaitsLookup(request), !held.contains(request) { held.append(request) }
            return lookUpHeld()
        }
        var effects: [AppEffect] = []
        for effect in windowRouting.resolved(request, resolution, active: active) {
            if case .draft(let request, let work) = effect {
                effects += begin(work, for: request, active: active)
            } else {
                effects += given([effect])
            }
        }
        return effects
    }

    private mutating func begin(_ work: DraftRequest, for request: OpenRequest, active: Bool) -> [AppEffect] {
        switch work {
        // A lookup can find the lease of a board this process holds by now: asking for the board again
        // tells who holds it.
        case .show(let id), .busy(let id), .reopen(let id):
            return take(draftRouting.reopen(id), for: request, active: active)
        case .start(let images):
            return take(draftRouting.start(images), for: request, active: active)
        case .add(let id, let images):
            // Saved since the lookup, the board takes no images: its window says so.
            if draftRouting.retired[id] != nil { return lookUp(windowRouting.lookUpAgain(request)) }
            return begin(.add(Drop(images)), on: id) + ended(request)
        }
    }

    /// What came of making or reopening a temporary board, as `DraftRouting.opened` takes it.
    public mutating func opened(_ completed: CompletedOpening, active: Bool) -> [AppEffect] {
        let effects = draftRouting.opened(completed)
        guard !draftRouting.isOpening(completed.opening),
              let asked = openings.firstIndex(where: { $0.opening == completed.opening })
        else { return [] }
        return take(effects, for: openings.remove(at: asked).request, active: active)
    }

    /// Does for `request` what the temporary boards give, in order: the request goes on only while a board is
    /// made or reopened for it, or looked up again where it was saved.
    mutating func take(_ effects: [DraftEffect], for request: OpenRequest, active: Bool) -> [AppEffect] {
        var given: [AppEffect] = []
        var goesOn = false
        for effect in effects {
            switch effect {
            case .open(let opening):
                openings.append((opening, request))
                given.append(.open(opening))
                goesOn = true
            case .opened(let id, let first):
                given += windowRouting.openDraft(
                    id, at: draftRouting.boardURL(of: id).filePath, watch: watch(of: id), for: request, active: active
                ).map(AppEffect.window)
                if let first, !first.thumbnailWarnings.isEmpty { given += say(.added(first.thumbnailWarnings), about: id) }
            case .refused(.retired(_, .saved(let board))):
                given += lookUp(windowRouting.lookUpAgain(request, at: board))
                goesOn = true
            case .refused(let refusal):
                if case .busy(let id) = refusal, let listed = found.firstIndex(where: { $0.id == id }) {
                    found[listed] = RecoveryEntry(id: id, folder: found[listed].folder, state: .inUse, changed: found[listed].changed)
                }
                given += windowRouting.refuse(request, refusal).map(AppEffect.window)
            case .show(let id):
                given += windowRouting.showDraft(id, watch: watch(of: id), for: request, active: active).map(AppEffect.window)
            case .session(let effect):
                given += follow([effect])
            }
        }
        return goesOn ? given : given + ended(request)
    }

    private mutating func ended(_ request: OpenRequest) -> [AppEffect] {
        reopening[request] = nil
        return given(windowRouting.ended(request))
    }

    private func watch(of id: DraftID) -> WatchGeneration {
        guard let watch = draftRouting.watch(of: id) else { preconditionFailure("temporary board \(id) has no window") }
        return watch
    }

    private mutating func begin(_ work: DraftWork, on id: DraftID) -> [AppEffect] {
        began(draftRouting.begin(work, on: id), on: id)
    }

    /// What asking for a write on the temporary board `id`, which has a window, gave.
    private mutating func began(_ start: WorkStart, on id: DraftID) -> [AppEffect] {
        switch start {
        case .run(let operation): follow([.run(operation)])
        case .busy(let kind): say(.busy(kind), about: id)
        case .deciding: say(.deciding, about: id)
        case .retired(let retirement): preconditionFailure("temporary board \(id) is gone, \(retirement), and has a window")
        }
    }

    /// Adds the images of the last add that failed on the temporary board of the window `window` again, when that
    /// add is known to have added none. Nothing otherwise, as when asked twice.
    public mutating func addAgain(on window: WindowID) -> [AppEffect] {
        guard let id = windowRouting.draft(in: window), let drop = draftRouting.retryOffer(for: id),
              let start = draftRouting.retry(drop, on: id)
        else { return [] }
        return began(start, on: id)
    }

    /// Saves the temporary board of the window `window` at `destination`, chosen in the Save panel. Nothing
    /// for another window, as once the board was saved and its window replaced.
    public mutating func save(_ window: WindowID, to destination: ConfirmedDestination) -> [AppEffect] {
        guard let id = windowRouting.draft(in: window) else { return [] }
        return begin(.save(to: destination), on: id)
    }

    /// Copies the board of the window `window`, temporary or saved, to `destination`, chosen in the Save As
    /// panel. Nothing for a window with no board.
    public mutating func copy(_ window: WindowID, to destination: ConfirmedDestination) -> [AppEffect] {
        if let id = windowRouting.draft(in: window) { return begin(.copy(to: destination), on: id) }
        guard let source = windowRouting.savedBoard(in: window) else { return [] }
        let copy = SavedCopy(of: source, to: destination, from: window, store: store)
        guard draftRouting.begin(copy) else { return windowRouting.say(.quitting, on: window).map(AppEffect.window) }
        return [.copy(copy)]
    }

    /// Whether a PNG of the board of the window `window` starts now: not of a temporary board a write runs on, and of
    /// none once a quit was asked for.
    public func startsExport(of window: WindowID) -> Bool {
        guard board(in: window) != nil, draftRouting.startsCopies else { return false }
        return windowRouting.draft(in: window).map { draftRouting.writes[$0] == nil } ?? true
    }

    /// Whether Share… starts on the window `window` now: as an export does, but not while the PNG of a share asked
    /// for there is written.
    public func startsShare(of window: WindowID) -> Bool {
        startsExport(of: window) && !draftRouting.pictures.contains { $0.window == window && $0.isShare }
    }

    /// Writes a PNG, for `use`, of the board of the window `window`, where the board is now. Nothing for a window with
    /// no board, as once its temporary board was saved and the window replaced.
    public mutating func picture(of window: WindowID, for use: BoardPicture.Use) -> [AppEffect] {
        guard let board = board(in: window) else { return [] }
        if let id = windowRouting.draft(in: window), let kind = draftRouting.writes[id] { return say(.busy(kind), about: id) }
        let picture = BoardPicture(of: board, in: window, for: use)
        guard draftRouting.begin(picture) else { return notMade(use, "Tack is about to quit", on: window) }
        return [.picture(picture)]
    }

    /// What came of a PNG. An export that failed stops a quit waiting, so that its window can say why. A share stops
    /// none, and its PNG is offered to nobody once a quit was asked for. Given again, it changes nothing.
    public mutating func pictured(_ completed: CompletedPicture) -> [AppEffect] {
        let picture = completed.picture
        let quits = !draftRouting.startsCopies
        switch completed.outcome {
        case .success(let place):
            guard let effects = draftRouting.ended(picture, stopsQuit: false) else { return [] }
            guard case .share(let folder, let fromControls) = picture.use, !quits else { return follow(effects) }
            return [.offer(place, in: folder, on: picture.window, fromControls: fromControls)] + follow(effects)
        case .failure(let error):
            guard let effects = draftRouting.ended(picture, stopsQuit: !picture.isShare) else { return [] }
            return notMade(picture.use, error.message, on: picture.window) + follow(effects)
        }
    }

    /// Share… on the window `window` shared nothing, for this reason: no PNG was made, or a service failed.
    public mutating func notShared(_ reason: String, on window: WindowID) -> [AppEffect] {
        sayLasting(.notShared(reason: reason), on: window)
    }

    /// No PNG for `use` was made of the board of the window `window`, for this reason.
    private mutating func notMade(_ use: BoardPicture.Use, _ reason: String, on window: WindowID) -> [AppEffect] {
        switch use {
        case .export: sayLasting(.notExported(reason: reason), on: window)
        case .share: notShared(reason, on: window)
        }
    }

    /// Says `news` on the window `window`, or in a window of its own once that closed, or while a save or a move to
    /// the Trash of its temporary board, which closes it, runs.
    private mutating func sayLasting(_ news: WindowNews, on window: WindowID) -> [AppEffect] {
        let effects = switch windowRouting.draft(in: window).flatMap({ draftRouting.writes[$0] }) {
        case .saving, .trashing: news.message.map { windowRouting.showProblem($0) } ?? []
        case .adding, .copying, nil: windowRouting.say(news, on: window)
        }
        return effects.map(AppEffect.window)
    }

    /// What came of a write, as `DraftRouting.complete` takes it. `key` is the key window, nil while Tack is
    /// not active: a board the write leads to opens key only in its place.
    public mutating func completed(_ completed: CompletedOperation, key: WindowID?) -> [AppEffect] {
        let saving = draftRouting.isSaving
        let effects = follow(draftRouting.complete(completed), key: key)
        if saving, !draftRouting.isSaving { outdated = windowRouting.awaitingLookup.subtracting(held) }
        return effects + lookUpHeld()
    }

    /// What came of a copy of a saved board; `key` is as `completed` takes it. Given again, it changes
    /// nothing.
    public mutating func copied(_ completed: CompletedCopy, key: WindowID?) -> [AppEffect] {
        let window = completed.copy.window
        switch completed.outcome {
        case .success(let copied):
            guard let effects = draftRouting.ended(completed.copy, made: true) else { return [] }
            // A question open, on another board's window too, keeps the keyboard.
            let takesKey = key == window && draftRouting.question == nil
            let shown = windowRouting.say(.copied(copied), on: window) + windowRouting.openCopy(at: copied.board, key: takesKey)
            return shown.map(AppEffect.window) + follow(effects)
        case .failure(let failure):
            guard let effects = draftRouting.ended(completed.copy, made: false) else { return [] }
            return windowRouting.say(.notCopied(failure), on: window).map(AppEffect.window) + follow(effects)
        }
    }

    /// Does what the temporary boards give, in order.
    mutating func follow(_ effects: [SessionEffect], key: WindowID? = nil) -> [AppEffect] {
        var given: [AppEffect] = []
        for (index, effect) in effects.enumerated() {
            let next = effects.dropFirst(index + 1).first
            switch effect {
            case .run(let operation):
                if draftRouting.dispatch(operation) { given.append(.write(operation)) }
            case .prompt(let question):
                let after = failures.removeValue(forKey: question.draft)
                given.append(.ask(question, on: windowRouting.window(of: question.draft), after: after))
            case .withdraw(let question): given.append(.withdraw(question))
            case .closeWindow(let id), .trashed(let id): given += windowRouting.closeDraft(id).map(AppEffect.window)
            case .replyToQuit(let quits): given.append(.replyToQuit(quits))
            case .added(let id, let round): given += say(.added(round.thumbnailWarnings), about: id)
            case .addFailed(let id, let error, let commit):
                given += say(.notAdded(error, commit), about: id)
                if commit.next == .readAgain { given += readAgain(windowRouting.window(of: id)) }
            case .saveFailed(let id, let failure):
                failures[id] = .notSaved(failure)
                given += say(.notSaved(failure), about: id)
            case .copied(let id, let copied):
                let window = windowRouting.window(of: id)
                failures[id] = nil
                given += say(.copied(copied), about: id)
                // A question that comes after it, on another board's window too, keeps the keyboard.
                var asks = false
                if case .prompt = next { asks = true }
                given += windowRouting.openCopy(at: copied.board, key: key == window && !asks).map(AppEffect.window)
            case .copyFailed(let id, let failure):
                failures[id] = .notCopied(failure)
                given += say(.notCopied(failure), about: id)
            case .saved(let id, let saved):
                if case .closeWindow(id) = next {
                    // Its window closes: what stays of the temporary folder is said in a window of its own.
                    given += WindowNews.saved(saved).message.map { windowRouting.showProblem($0).map(AppEffect.window) } ?? []
                } else {
                    given += windowRouting.replaceDraft(id, with: saved, key: key == windowRouting.window(of: id)).map(AppEffect.window)
                }
            case .trashFailed(let id, let failure): given += say(.notTrashed(failure), about: id)
            }
        }
        failures = failures.filter { draftRouting.awaitsQuestion($0.key) }
        return given
    }

    private mutating func say(_ news: WindowNews, about id: DraftID) -> [AppEffect] {
        windowRouting.say(news, on: windowRouting.window(of: id)).map(AppEffect.window)
    }

    /// Looks for the temporary boards a crash left: `asked` in File > Recover Temporary Boards…, or else for
    /// the offer a launch makes. Nothing in bench mode.
    public func recover(asked: Bool) -> [AppEffect] {
        windowRouting.bench ? [] : [.scan(RecoveryScan(asked: asked, in: store))]
    }

    /// What a scan found, in place of what the one before it did. A launch's shows nothing when it found
    /// nothing; `active` says whether Tack is active.
    public mutating func recovered(_ completed: CompletedScan, active: Bool) -> [AppEffect] {
        recoveryMessage = nil
        switch completed.found {
        case .success(let entries):
            found = entries
            if completed.asked, recovery.isEmpty { recoveryMessage = "No temporary boards to recover." }
        case .failure(let error):
            found = []
            recoveryMessage = "Couldn’t look for temporary boards. \(sentence(error.message))"
        }
        return recovery.isEmpty ? [] : [.showRecovery(key: completed.asked && active)]
    }

    /// What the recovery window shows now: not a board held here, or saved or moved to the Trash here. The
    /// window closes once this is empty.
    public var recovery: RecoveryList {
        let entries = found.filter { !draftRouting.drafts.held.contains($0.id) && draftRouting.retired[$0.id] == nil }
        return RecoveryList(entries: entries, message: recoveryMessage, busy: draftRouting.trashing.union(reopening.values))
    }

    /// Does `choice`, made for `entry` in the recovery window. Nothing for an entry the window does not show
    /// any more, or a choice it does not offer.
    public mutating func choose(_ choice: RecoveryChoice, for entry: RecoveryEntry, active: Bool) -> [AppEffect] {
        guard recovery.choices(for: entry).contains(choice) else { return [] }
        switch choice {
        case .reopen:
            let request = windowRouting.requestWork()
            reopening[request] = entry.id
            return take(draftRouting.reopen(entry.id), for: request, active: active)
        case .openSaved(let board): return pick([.url(board)], from: nil)
        case .reveal: return [.reveal(entry.folder)]
        case .later:
            found.removeAll { $0 == entry }
            return []
        case .moveToTrash: return [.confirmTrash(entry)]
        }
    }

    /// Moves `entry`'s folder to the Trash, confirmed. Nothing for an entry the window shows otherwise now.
    public mutating func trash(_ entry: RecoveryEntry) -> [AppEffect] {
        guard recovery.choices(for: entry).contains(.moveToTrash) else { return [] }
        draftRouting.beginTrashing(entry.id)
        recoveryMessage = nil
        return [.trash(RecoveryTrash(entry, in: store))]
    }

    /// What came of a move to the Trash from recovery: a quit waiting on it goes ahead only once it was made.
    /// Nothing when it was given already.
    public mutating func trashed(_ completed: CompletedTrash) -> [AppEffect] {
        var made = false
        if case .moved = completed.outcome { made = true }
        guard let effects = draftRouting.endedTrashing(completed.id, made: made) else { return [] }
        let listed = found.firstIndex { $0.id == completed.id }
        switch completed.outcome {
        case .moved:
            if let listed { found.remove(at: listed) }
            return follow(effects)
        case .changed(let now?):
            if let listed { found[listed] = now }
            recoveryMessage = "The board changed since it was listed, so it was not moved to the Trash."
        case .changed(nil):
            if let listed { found.remove(at: listed) }
            recoveryMessage = "The board’s folder is gone, so nothing was moved to the Trash."
        case .failed(let failure):
            let news = WindowNews.notTrashed(failure)
            recoveryMessage = [news.message, news.details].compactMap(\.self).joined(separator: " ")
        }
        return [.showRecovery(key: false)] + follow(effects)
    }

    /// Reads the board of the window `window`, saved or temporary, again, under another watcher, as Retry asks.
    /// Nothing for a window with no board.
    public mutating func readAgain(_ window: WindowID) -> [AppEffect] {
        let watch: WatchGeneration
        if let id = windowRouting.draft(in: window) {
            watch = draftRouting.readAgain(id)
        } else if windowRouting.savedBoard(in: window) != nil {
            watch = WatchGeneration()
        } else {
            return []
        }
        return windowRouting.readAgain(window, by: watch).map(AppEffect.window)
    }

    /// The window `window` is to close: a temporary board's only once the board is settled, as
    /// `DraftRouting.close` takes it.
    public mutating func close(_ window: WindowID) -> Ending {
        guard let id = windowRouting.draft(in: window) else { return .now }
        return .later(follow(draftRouting.close(id)))
    }

    /// Takes the answer to `question`, as `DraftRouting.answer` takes it.
    public mutating func answer(_ answer: CloseAnswer, to question: CloseQuestion) -> [AppEffect] {
        follow(draftRouting.answer(answer, to: question))
    }

    /// The app is asked to quit, as `DraftRouting.requestQuit` takes it.
    public mutating func requestQuit() -> Ending {
        switch draftRouting.requestQuit() {
        case .now: return .now
        case .later(let effects): return .later(follow(effects))
        }
    }

    /// Whether the app offers to cancel the quit by itself, as `DraftRouting.offersCancelQuit` says.
    public var offersCancelQuit: Bool { draftRouting.offersCancelQuit }

    /// Cancels the quit waiting, as `DraftRouting.cancelQuit` does.
    public mutating func cancelQuit() -> [AppEffect] {
        follow(draftRouting.cancelQuit())
    }

    /// The app told AppKit the answer `.replyToQuit` gave.
    public mutating func quitReplied() {
        draftRouting.quitReplied()
    }

    /// A window applied a reading of its board, as `WindowRouting.read` takes it.
    public mutating func read(
        _ reading: Result<BoardSnapshot, TackError>, by watch: WatchGeneration, in window: WindowID, status: BoardStatus
    ) -> [AppEffect] {
        windowRouting.read(reading, by: watch, in: window, status: status).map(AppEffect.window)
    }

    /// The window `window` closed, as `WindowRouting.closed` takes it.
    public mutating func closed(_ window: WindowID) -> [AppEffect] {
        windowRouting.closed(window).map(AppEffect.window)
    }
}
