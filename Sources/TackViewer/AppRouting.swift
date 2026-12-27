import Foundation
import TackCore

/// What the app is to do once AppRouting's state changed, in order.
public enum AppEffect: Equatable, Sendable {
    /// Do this to a window, or look this request up. `.draft`, `.add` and `.offerRecovery` are never given: AppRouting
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
    /// Make this change to a board's sheets on the queue of writes, then give what came of it to `changed`.
    case change(SheetWrite)
    /// Tell the window, which asked for this change to its board's sheets, what came of it.
    case changed(SheetChange, Result<WrittenSheet, SheetRefusal>, on: WindowID)
    /// Make this edit of what is on a board's sheets on the queue of writes, then give what came of it to `edited`.
    case edit(EditWrite)
    /// Tell the window, which asked for this edit, what came of it.
    case edited(BoardEdit, Result<WrittenBoard, EditRefusal>, on: WindowID)
    /// Make this Send of a saved board's comments on the queue of writes, then give what came of it to `sent`.
    case send(SendWrite)
    /// Tell the window, which asked for the Send, what came of it.
    case sent(Result<SentBoard, EditRefusal>, on: WindowID)
    /// Tell the window that images dropped on it, or the ones its temporary board was made with, were put on the board as
    /// these pieces.
    case dropped(SheetPieces, on: WindowID)
    /// Add these images to a saved board on the queue of writes, then give what came of it to `added`.
    case add(RoundWrite)
    /// Tell the window, whose saved board in this folder images were dropped on, what came of them.
    case added(RoundOutcome, in: FileID, on: WindowID)
    /// Make a file of this image pasted on the queue that looks requests up, then give what came of it to `converted`.
    case convert(PastedImage)
    /// Remove this file of an image pasted: no add takes it any more.
    case discard(PastedFile)
    /// Do what Save… does on this window: it was chosen while the change made now was under way.
    case saveAgain(WindowID)
    /// Do what Save As… does on this window: it was chosen while the change made now was under way.
    case saveAsAgain(WindowID)
    /// Close this window as its close button does: that was asked for while the change made now was under way.
    case closeAgain(WindowID)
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

/// What waits for the change made by hand that a window is writing to its board. A change that is made has it go on, and
/// one that is refused drops it.
public enum SheetWish: Equatable, Sendable {
    /// Another change: the plus was pressed.
    case change(SheetChange)
    /// Save… was chosen.
    case save
    /// Save As… was chosen.
    case saveAs
    /// The window was asked to close.
    case close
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
    /// What waits on each window for the change made by hand that is being written to its board: what was asked for last. A
    /// quit takes the place of all of them.
    private var wishes: [WindowID: SheetWish] = [:]
    /// The name typed in each window since the one being written on its board, which is written before what waits goes on.
    private var namesTypedSince: [WindowID: SheetChange] = [:]
    /// The edit asked for in each window since the change being written to its board, and made after that, whatever comes of
    /// it.
    private var editsSince: [WindowID: BoardEdit] = [:]
    /// The images dropped on the saved board of each window, for the folder it showed, since the change being written there:
    /// they are added after that, whatever comes of it.
    private var dropsSince: [WindowID: (drop: Drop, folder: FileID)] = [:]
    /// The files made of images pasted that an add takes, or can take again.
    private var pastedFiles: [PastedFile] = []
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
    /// temporary board a write runs on, or an image pasted is made ready for, is neither saved nor copied until that
    /// ends, and no saved board is copied once a quit was asked for.
    public func menu(key: WindowID?) -> MenuEligibility {
        let menu = windowRouting.menu(key: key)
        let starts = key.flatMap { window in
            windowRouting.draft(in: window).map { draftRouting.writes[$0] == nil && !addsImages(on: window) }
        } ?? draftRouting.startsCopies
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

    /// `offer` was dropped on the window `window`, which showed the sheet `sheet` of the board in `folder`, nil for a window
    /// that showed none. Images go to that sheet, whichever one the window shows once they are looked up, and on a saved
    /// board only to that folder: with none shown a saved board gets no images.
    public mutating func drop(
        _ offer: [OfferedItem], on window: WindowID, showing sheet: SheetID?, in folder: FileID? = nil
    ) -> [AppEffect] {
        lookUp(windowRouting.drop(offer, on: window, showing: sheet, in: folder))
    }

    /// Whether a paste on the window `window` starts now: not while anything asked for there is under way or a change made there
    /// by hand is being written, nor on a temporary board a write runs on or that is about to be asked about, and on none once
    /// a quit was asked for. Never in bench mode.
    public func startsPaste(on window: WindowID) -> Bool {
        guard draftRouting.startsCopies, windowRouting.takesPaste(on: window), !isChanging(window) else { return false }
        return windowRouting.draft(in: window).map { draftRouting.writes[$0] == nil && !draftRouting.awaitsQuestion($0) } ?? true
    }

    /// `clipping` was pasted on the window `window`, which showed the sheet `sheet` of the board in `folder`, nil for a window
    /// that showed none. Files go where a drop of them goes. An image goes to that sheet as a round of its own, on the blank
    /// board to a temporary board, once a file is made of it: a change made by hand there, a save, a close and a quit wait for
    /// that. Nothing while no paste starts there.
    public mutating func paste(
        _ clipping: Clipping, on window: WindowID, showing sheet: SheetID?, in folder: FileID?
    ) -> [AppEffect] {
        guard startsPaste(on: window) else { return [] }
        let bytes: Data
        switch clipping {
        case .files(let offer): return drop(offer, on: window, showing: sheet, in: folder)
        case .image(let image): bytes = image
        }
        let destination: PastedImage.Destination
        if let id = windowRouting.draft(in: window) {
            // A window that has not read its board shows its first sheet then, which every temporary board is made with.
            destination = .draft(id, sheet ?? .initial)
        } else if windowRouting.savedBoard(in: window) == nil {
            destination = .blankBoard
        } else if let sheet, let folder {
            destination = .savedBoard(sheet, in: folder)
        } else {
            return [.window(.refuse(.noSheetShown, on: window))]
        }
        let paste = PastedImage(bytes, on: window, for: windowRouting.paste(on: window), to: destination)
        draftRouting.begin(.paste(paste))
        return [.convert(paste)]
    }

    /// What came of the file of an image pasted: made, the image is added where it was pasted, and what waited for it goes on
    /// after that. Refused, it drops what waited, stops a quit waiting, and says why. Given again, it changes nothing.
    public mutating func converted(_ completed: CompletedPaste, active: Bool) -> [AppEffect] {
        let paste = completed.paste
        guard draftRouting.handWrites.contains(.paste(paste)) else { return [] }
        let file: PastedFile
        switch completed.outcome {
        case .success(let made): file = made
        case .failure(let refusal): return ended(paste, saying: .notPasted(refusal)) + ended(paste.request)
        }
        pastedFiles.append(file)
        let images = [ImportRequest(source: file.url, label: nil)]
        switch paste.destination {
        // What is started here starts before the paste ends, for a quit to wait for it.
        case .blankBoard:
            return take(draftRouting.start(images, quitWaits: true), for: paste.request, active: active) + ended(paste)
        case .draft(let id, let sheet): return begin(.add(Drop(images, on: sheet)), on: id) + ended(paste) + ended(paste.request)
        case .savedBoard(let sheet, let folder):
            guard let board = windowRouting.savedBoard(in: paste.window) else {
                return ended(paste, saying: .notPut(.anotherBoard)) + ended(paste.request) + discardPastedFiles()
            }
            let round = RoundWrite(Drop(images, on: sheet), in: folder, on: board, in: paste.window)
            return ended(paste, then: round) + ended(paste.request)
        }
    }

    /// The file of the image pasted as `paste` is made, or not, which its window then says in `news`. What waited for it goes on,
    /// after `round`, when that is what the image is added as.
    private mutating func ended(
        _ paste: PastedImage, saying news: WindowNews? = nil, then round: RoundWrite? = nil
    ) -> [AppEffect] {
        let window = paste.window
        let next = round.map(HandWrite.round) ?? nextWrite(on: window)
        guard let effects = draftRouting.ended(.paste(paste), made: news == nil, next: next) else { return [] }
        return goOn(on: window, saying: news, with: next, made: news == nil) + follow(effects)
    }

    /// Has the files made of images pasted go that no add takes any more, nor can take again.
    private mutating func discardPastedFiles() -> [AppEffect] {
        guard !pastedFiles.isEmpty else { return [] }
        let sources = draftRouting.sources
        defer { pastedFiles.removeAll { !sources.contains($0.url) } }
        return pastedFiles.filter { !sources.contains($0.url) }.map(AppEffect.discard)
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
            switch effect {
            case .draft(let request, let work): effects += begin(work, for: request, active: active)
            case .add(let images, let sheet, let folder, let window): effects += add(Drop(images, on: sheet), in: folder, on: window)
            default: effects += given([effect])
            }
        }
        return effects
    }

    /// Adds `drop` to the saved board of the window `window`, where the board is now, while that is in `folder`, once the
    /// change made there by hand before it is written. Not while other images are being added there, or once a quit was asked
    /// for: the window says so.
    private mutating func add(_ drop: Drop, in folder: FileID, on window: WindowID) -> [AppEffect] {
        guard let board = windowRouting.savedBoard(in: window) else { return [] }
        guard draftRouting.startsCopies else { return windowRouting.say(.notPut(.quitting), on: window).map(AppEffect.window) }
        guard !addsImages(on: window) else { return windowRouting.say(.busy(.adding), on: window).map(AppEffect.window) }
        guard !isChanging(window) else {
            dropsSince[window] = (drop, folder)
            return []
        }
        let write = RoundWrite(drop, in: folder, on: board, in: window)
        draftRouting.begin(.round(write))
        return [.add(write)]
    }

    /// Whether images dropped on the window `window` are being added to its saved board, or are to be, or an image pasted there
    /// is made ready for that.
    private func addsImages(on window: WindowID) -> Bool {
        dropsSince[window] != nil || draftRouting.handWrites.contains {
            switch $0 {
            case .round, .paste: $0.window == window
            case .sheets, .edit, .send: false
            }
        }
    }

    /// What came of images added to a saved board. Once they are on it, what the window said before goes, and what waited for
    /// them goes on; refused, or when that is not known, it drops what waited, stops a quit waiting, and says why. Given again,
    /// it changes nothing.
    public mutating func added(_ completed: CompletedRound) -> [AppEffect] {
        let (write, outcome) = (completed.write, completed.outcome)
        let made = if case .added = outcome { true } else { false }
        let next = nextWrite(on: write.window)
        guard let effects = draftRouting.ended(.round(write), made: made, next: next) else { return [] }
        return [.added(outcome, in: write.folder, on: write.window)]
            + goOn(on: write.window, saying: outcome.news, with: next, made: made) + follow(effects) + discardPastedFiles()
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
            // Saved since the lookup, the board is in the saved board's window now: looked up again, the images go there.
            if draftRouting.retired[id] != nil { return lookUp(windowRouting.lookUpAgain(request)) }
            guard !addsImages(on: windowRouting.window(of: id)) else { return say(.busy(.adding), about: id) + ended(request) }
            // A window that had not read its board then was to show its first sheet, which every temporary board is
            // made with.
            return begin(.add(Drop(images, on: windowRouting.sheet(of: request) ?? .initial)), on: id) + ended(request)
        }
    }

    /// What came of making or reopening a temporary board, as `DraftRouting.opened` takes it.
    public mutating func opened(_ completed: CompletedOpening, active: Bool) -> [AppEffect] {
        let effects = draftRouting.opened(completed)
        guard !draftRouting.isOpening(completed.opening),
              let asked = openings.firstIndex(where: { $0.opening == completed.opening })
        else { return [] }
        return take(effects, for: openings.remove(at: asked).request, active: active) + discardPastedFiles()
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
                given += dropped(first?.pieces, on: id)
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
        guard let id = windowRouting.draft(in: window), let drop = draftRouting.retryOffer(for: id) else { return [] }
        guard !addsImages(on: window) else { return say(.busy(.adding), about: id) }
        return draftRouting.retry(drop, on: id).map { began($0, on: id) } ?? []
    }

    /// Whether `wish` waits on the window `window`, in place of what waited there before: while a change made there by hand
    /// is being written to its board.
    public mutating func waits(_ wish: SheetWish, on window: WindowID) -> Bool {
        guard isChanging(window) else { return false }
        wishes[window] = wish
        return true
    }

    /// Whether a change made by hand in the window `window` is being written to its board.
    private func isChanging(_ window: WindowID) -> Bool { draftRouting.handWrites.contains { $0.window == window } }

    /// Why the plus makes no sheet on the board of the window `window` now: a save or a move to the Trash takes the
    /// temporary board away, it is about to be asked about, or a quit was asked for. Nil when it makes one.
    private func noSheetMade(in window: WindowID) -> WindowNews? {
        guard draftRouting.startsCopies else { return .sheetNotMade(.quitting) }
        guard let id = windowRouting.draft(in: window) else { return nil }
        return switch draftRouting.writes[id] {
        case .saving: .busy(.saving)
        case .trashing: .busy(.trashing)
        case .adding, .copying, nil: draftRouting.awaitsQuestion(id) ? .deciding : nil
        }
    }

    /// Whether typing a name for a sheet starts in the window `window` now: as the plus makes one, but not while a change
    /// is being made, so that at most one name waits to be written.
    public func namesSheets(in window: WindowID) -> Bool {
        board(in: window) != nil && noSheetMade(in: window) == nil && !isChanging(window)
    }

    /// Whether an edit of what is on its board's sheets starts in the window `window` now: as the plus makes a sheet, but not
    /// while another edit is being made, or is to be, nor while images are being added to its saved board.
    public func editsBoard(in window: WindowID) -> Bool {
        let isEditing = editsSince[window] != nil || draftRouting.handWrites.contains {
            if case .edit(let write) = $0 { write.window == window } else { false }
        }
        return board(in: window) != nil && noSheetMade(in: window) == nil && !isEditing && !addsImages(on: window)
    }

    /// Whether pictures and rounds are put elsewhere on their board in the window `window` now: as an edit starts, but only
    /// while nothing else asked for there is under way. A PNG being written, of the board as it was, does not count.
    public func arrangesBoard(in window: WindowID) -> Bool {
        guard editsBoard(in: window), !isChanging(window), !windowRouting.isAsking(window),
              !draftRouting.copies.contains(where: { $0.window == window })
        else { return false }
        return windowRouting.draft(in: window).map { draftRouting.writes[$0] == nil } ?? true
    }

    /// Makes `edit` on the board of the window `window`, where the board is now, once the change made there by hand before it
    /// is written. Where the plus makes no sheet now, and while another edit waits already, it is refused, and the window says why.
    /// Nothing for a window with no board.
    public mutating func edit(_ edit: BoardEdit, on window: WindowID) -> [AppEffect] {
        guard let board = board(in: window) else { return [] }
        guard noSheetMade(in: window) == nil, editsSince[window] == nil else {
            let refusal = draftRouting.startsCopies ? EditRefusal.busy : .quitting
            return [.edited(edit, .failure(refusal), on: window)]
                + windowRouting.say(edit.news(of: refusal), on: window).map(AppEffect.window)
        }
        guard !isChanging(window) else {
            editsSince[window] = edit
            return []
        }
        let write = EditWrite(edit, on: board, in: window)
        draftRouting.begin(.edit(write))
        return [.edit(write)]
    }

    /// What came of an edit of what is on a board's sheets. Once it is made, what the window said before goes, and what waited
    /// for it goes on, after the name typed since is written; refused, it drops what waited, stops a quit waiting, and says
    /// why, and the name is written all the same. Given again, it changes nothing.
    public mutating func edited(_ completed: CompletedEdit) -> [AppEffect] {
        let (edit, window) = (completed.edit, completed.write.window)
        let refusal: EditRefusal? = if case .failure(let refusal) = completed.outcome { refusal } else { nil }
        let next = nextWrite(on: window)
        guard let effects = draftRouting.ended(.edit(completed.write), made: refusal == nil, next: next) else { return [] }
        let news = refusal.map(edit.news(of:)) ?? .edited
        return [.edited(edit, completed.outcome, on: window)]
            + goOn(on: window, saying: news, with: next, made: refusal == nil) + follow(effects)
    }

    /// Sends `reviewed`, all the Open comments of the saved board that the window `window` shows from `folder`, as one batch, while
    /// nothing else asked for there is under way: otherwise the window says why not. Nothing for a temporary board, which is saved
    /// first.
    public mutating func send(_ reviewed: [CommentReview], in folder: FileID, on window: WindowID) -> [AppEffect] {
        guard let board = board(in: window), windowRouting.draft(in: window) == nil else { return [] }
        guard arrangesBoard(in: window) else {
            let refusal = draftRouting.startsCopies ? EditRefusal.busy : .quitting
            return windowRouting.say(.notSent(refusal), on: window).map(AppEffect.window)
        }
        let write = SendWrite(reviewed, in: folder, on: board, window: window)
        draftRouting.begin(.send(write))
        return [.send(write)]
    }

    /// What came of a Send. What waited for it goes on as after an edit, and one refused is said. Given again, it changes nothing.
    public mutating func sent(_ completed: CompletedSend) -> [AppEffect] {
        let window = completed.write.window
        let refusal: EditRefusal? = if case .failure(let refusal) = completed.outcome { refusal } else { nil }
        let next = nextWrite(on: window)
        guard let effects = draftRouting.ended(.send(completed.write), made: refusal == nil, next: next) else { return [] }
        return [.sent(completed.outcome, on: window)]
            + goOn(on: window, saying: refusal.map(WindowNews.notSent) ?? .edited, with: next, made: refusal == nil) + follow(effects)
    }

    /// What is written to the board of the window `window` after the change being written there: the name typed since, or else
    /// the edit asked for since, or else the images dropped since.
    private func nextWrite(on window: WindowID) -> HandWrite? {
        guard let board = board(in: window) else { return nil }
        if let name = namesTypedSince[window] { return .sheets(SheetWrite(name, on: board, in: window)) }
        if let edit = editsSince[window] { return .edit(EditWrite(edit, on: board, in: window)) }
        return dropsSince[window].map { .round(RoundWrite($0.drop, in: $0.folder, on: board, in: window)) }
    }

    /// The change being written to the board of the window `window` ended, `made` or not, and the window says `news` of it, nil
    /// for nothing. `next`, what is written after it, starts, and with none what waited goes on, when it was made.
    private mutating func goOn(on window: WindowID, saying news: WindowNews?, with next: HandWrite?, made: Bool) -> [AppEffect] {
        if !made { wishes[window] = nil }
        let said = news.map { windowRouting.say($0, on: window).map(AppEffect.window) } ?? []
        switch next {
        case .sheets(let write):
            namesTypedSince[window] = nil
            return said + [.change(write)]
        case .edit(let write):
            editsSince[window] = nil
            return said + [.edit(write)]
        case .round(let write):
            dropsSince[window] = nil
            return said + [.add(write)]
        case .paste, .send: preconditionFailure("\(window) waits for neither a paste nor a Send")
        case nil: break
        }
        return switch wishes.removeValue(forKey: window) {
        case .change(let next): said + change(next, on: window)
        case .save: said + [.saveAgain(window)]
        case .saveAs: said + [.saveAsAgain(window)]
        case .close: said + [.closeAgain(window)]
        case nil: said
        }
    }

    /// Makes `change` to the sheets of the board of the window `window`, where the board is now, or has it wait for the
    /// one being made. A name that waits was typed since the one being written, and is written before what else waits goes
    /// on. Where the plus makes no sheet now, the window says why. Nothing for a window with no board.
    public mutating func change(_ change: SheetChange, on window: WindowID) -> [AppEffect] {
        guard let board = board(in: window) else { return [] }
        if case .rename = change.kind, isChanging(window) {
            namesTypedSince[window] = change
            return []
        }
        if let news = noSheetMade(in: window) { return windowRouting.say(news, on: window).map(AppEffect.window) }
        guard !waits(.change(change), on: window) else { return [] }
        let write = SheetWrite(change, on: board, in: window)
        draftRouting.begin(.sheets(write))
        return [.change(write)]
    }

    /// What came of a change to a board's sheets. Once it is made, what the window said before goes, and what waited for
    /// it goes on, after the name typed since is written; refused, it drops both, stops a quit waiting, and says why. An edit
    /// asked for since is made in either case, and so are images dropped since added. Given again, it changes nothing.
    public mutating func changed(_ completed: CompletedSheetWrite) -> [AppEffect] {
        let (change, window) = (completed.write.change, completed.write.window)
        let refusal: SheetRefusal? = if case .failure(let refusal) = completed.outcome { refusal } else { nil }
        guard draftRouting.handWrites.contains(.sheets(completed.write)) else { return [] }
        if refusal != nil { namesTypedSince[window] = nil }
        let next = nextWrite(on: window)
        guard let effects = draftRouting.ended(.sheets(completed.write), made: refusal == nil, next: next) else { return [] }
        let news = refusal.map(change.news(of:)) ?? .sheetChanged
        return [.changed(change, completed.outcome, on: window)]
            + goOn(on: window, saying: news, with: next, made: refusal == nil) + follow(effects)
    }

    /// Saves the temporary board of the window `window` at `destination`, chosen in the Save panel. Nothing
    /// for another window, as once the board was saved and its window replaced. While a change to its sheets is being
    /// made the board stays, and Save… asks again once that ended.
    public mutating func save(_ window: WindowID, to destination: ConfirmedDestination) -> [AppEffect] {
        guard let id = windowRouting.draft(in: window), !waits(.save, on: window) else { return [] }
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

    /// Writes a PNG, for `use`, of `sheet` on the board of the window `window`, where the board is now. Nothing for a
    /// window with no board, as once its temporary board was saved and the window replaced.
    public mutating func picture(of window: WindowID, showing sheet: PicturedSheet, for use: BoardPicture.Use) -> [AppEffect] {
        guard let board = board(in: window) else { return [] }
        if let id = windowRouting.draft(in: window), let kind = draftRouting.writes[id] { return say(.busy(kind), about: id) }
        let picture = BoardPicture(of: sheet, on: board, in: window, for: use)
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
            let reason: String
            if case .selection = picture.use, case .panelNotFound = error {
                reason = "A picture you selected is no longer on that sheet. Select again."
            } else {
                reason = error.message
            }
            return notMade(picture.use, reason, on: picture.window) + follow(effects)
        }
    }

    /// Share… on the window `window` shared nothing, for this reason: no PNG was made, or a service failed.
    public mutating func notShared(_ reason: String, on window: WindowID) -> [AppEffect] {
        sayLasting(.notShared(reason: reason), on: window)
    }

    /// No PNG for `use` was made of the board of the window `window`, for this reason.
    private mutating func notMade(_ use: BoardPicture.Use, _ reason: String, on window: WindowID) -> [AppEffect] {
        switch use {
        case .export, .selection: sayLasting(.notExported(reason: reason), on: window)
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
        return effects + lookUpHeld() + discardPastedFiles()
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
            case .added(let id, let round): given += say(.added(round.thumbnailWarnings), about: id) + dropped(round.pieces, on: id)
            case .kept(let id, let pieces): given += dropped(pieces, on: id)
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

    private func dropped(_ pieces: SheetPieces?, on id: DraftID) -> [AppEffect] {
        pieces.map { [.dropped($0, on: windowRouting.window(of: id))] } ?? []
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

    /// The window `window` is to close: only once the change being made to its board's sheets is made, and a temporary
    /// board's only once the board is settled, as `DraftRouting.close` takes it.
    public mutating func close(_ window: WindowID) -> Ending {
        guard !waits(.close, on: window) else { return .later([]) }
        guard let id = windowRouting.draft(in: window) else { return .now }
        return .later(follow(draftRouting.close(id)))
    }

    /// Takes the answer to `question`, as `DraftRouting.answer` takes it.
    public mutating func answer(_ answer: CloseAnswer, to question: CloseQuestion) -> [AppEffect] {
        follow(draftRouting.answer(answer, to: question))
    }

    /// The app is asked to quit, as `DraftRouting.requestQuit` takes it.
    public mutating func requestQuit() -> Ending {
        wishes = [:]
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
        wishes[window] = nil
        namesTypedSince[window] = nil
        editsSince[window] = nil
        dropsSince[window] = nil
        return windowRouting.closed(window).map(AppEffect.window)
    }
}
