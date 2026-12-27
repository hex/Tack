import Darwin
import Foundation
import TackCore

/// A window the app shows, named by `WindowRouting` when it asks for the window. No two are the same.
public struct WindowID: Hashable, Sendable, CustomStringConvertible {
    fileprivate let value = UUID()

    public var description: String { value.uuidString }
}

/// One request to show what a URL event, a drop or a picker leads to, from when it is made until
/// what it leads to shows or is refused. No two are the same.
public struct OpenRequest: Hashable, Sendable {
    public let origin: OpenOrigin
    fileprivate let value = UUID()
}

/// One watcher of a window's board: the app tags each reading with the watcher that made it, and a
/// reading counts only while its watcher is the window's watcher. No two are the same.
public struct WatchGeneration: Hashable, Sendable {
    fileprivate let value = UUID()
}

/// A saved board's path, links resolved, compared byte for byte. Swift's String equality takes two
/// names that differ only in Unicode normalization for one, but a volume can hold both as two
/// folders, so each is a board of its own.
private struct BoardPath: Hashable, Sendable {
    let path: String

    static func == (left: BoardPath, right: BoardPath) -> Bool {
        left.path.utf8.elementsEqual(right.path.utf8)
    }

    func hash(into hasher: inout Hasher) {
        for byte in path.utf8 { hasher.combine(byte) }
    }
}

/// What a request leads to, looked up off the main thread, as the app looks it up: BoardIntake's
/// intent and, for a saved board, the folder at its path then, or nil when the path leads to none.
public struct Resolution: Equatable, Sendable {
    public let intent: DropIntent
    public let folder: FileID?

    /// A URL event's URL, as `BoardIntake.resolve` takes it: of a board, nothing is checked but where
    /// it is, so a board that cannot be read opens a window that says why.
    public init(_ url: URL, drafts: DraftOwnership) {
        self.init(BoardIntake.resolve(url, origin: .urlEvent, drafts: drafts))
    }

    /// An offer dropped on `target`, or picked from it, as `BoardIntake.classify` takes it: a lone
    /// board is opened once to check it.
    public init(_ offer: [OfferedItem], on target: DropTarget, drafts: DraftOwnership) {
        self.init(BoardIntake.classify(offer, on: target, drafts: drafts))
    }

    /// Whether it leads to images being added, to a board or to one started for them.
    var addsImages: Bool {
        switch intent {
        case .startDraft, .addRound, .addToBoard: true
        case .open, .refused, .reuse, .busy, .reopen: false
        }
    }

    /// Whether it says what was found at a path, which another board may be at since. A temporary board is
    /// named by its id, which stands for it wherever a save puts it.
    var restsOnPath: Bool {
        switch intent {
        case .open, .refused: true
        case .reuse, .busy, .reopen, .startDraft, .addRound, .addToBoard: false
        }
    }

    private init(_ intent: DropIntent) {
        self.intent = intent
        var info = stat()
        guard case .open(let board) = intent, stat(board.path, &info) == 0 else {
            folder = nil
            return
        }
        folder = FileID(info)
    }
}

/// Work on a temporary board a request leads to, for the app's temporary boards to do.
public enum DraftRequest: Equatable, Sendable {
    /// Show the window of this temporary board, which this process holds.
    case show(DraftID)
    /// Another copy of Tack holds this temporary board: say so, and open nothing.
    case busy(DraftID)
    /// Reopen this temporary board, which nobody holds, through the store.
    case reopen(DraftID)
    /// Make a temporary board whose first round holds these images.
    case start([ImportRequest])
    /// Add these images to this temporary board, which this process holds, as one round.
    case add(DraftID, [ImportRequest])
}

/// What the app is to do once routing's state changed, in order.
public enum WindowEffect: Equatable, Sendable {
    /// Make the blank board `id` and show it, key when `key`.
    case showBlankBoard(WindowID, key: Bool)
    /// Look for temporary boards a crash left, and offer to recover them: never reopen one unasked.
    case offerRecovery
    /// Bring the minimized window back.
    case restore(WindowID)
    /// Look up, off the main thread, what the URL event's URL leads to, then give it to `resolved`.
    case resolve(OpenRequest, URL)
    /// Open a window for the saved board at `path`, read and followed by the watcher `watch`, filling the
    /// screen the window `screenOf` is on unless the board has a frame of its own, in front of the
    /// screen, and key only when `key`.
    case openBoard(WindowID, path: String, watch: WatchGeneration, screenOf: WindowID?, key: Bool)
    /// Read the board of window `id` again under the watcher `watch`, which follows the folder at its
    /// path now: the window's watcher before stops.
    case watchAgain(WindowID, WatchGeneration)
    /// Bring window `id` to the front of the screen, key only when `key`.
    case orderFront(WindowID, key: Bool)
    /// Close window `id`: it is no longer routing's.
    case close(WindowID)
    /// Add the saved board at this URL, its path with links resolved, to the system's recent boards.
    case noteRecent(URL)
    /// Say on the window the request came from why it did nothing: the window stays as it is.
    case refuse(DropRefusal, on: WindowID)
    /// Look up `offer` on `target` as `Resolution(_:on:drafts:)` does, off the main thread, then give
    /// it to `resolved` for `request`.
    case lookUp(OpenRequest, [OfferedItem], DropTarget)
    /// Say, on the window `from` or with none, nil, that the recent board picked is no longer at its
    /// path, in these words, and offer Locate…, which picks a board from that window, Retry, which picks
    /// the recent board again, and Cancel.
    case locate(URL, message: String, from: WindowID?)
    /// Make the window `id`, in front of the screen and never key, saying in these words why a URL
    /// event did nothing.
    case showProblem(WindowID, String)
    /// Do this work on a temporary board for the request, then give what came of it and `ended`.
    case draft(OpenRequest, DraftRequest)
    /// Add these images to the saved board of the window, to its sheet `SheetID` and only while its folder is this one.
    case add([ImportRequest], SheetID, in: FileID, on: WindowID)
    /// Open a window for the temporary board `DraftID`, at `path`, read and followed by the watcher
    /// `watch`, filling the screen the window `screenOf` is on, in front of the screen, and key only when `key`.
    case openDraft(WindowID, DraftID, path: String, watch: WatchGeneration, screenOf: WindowID?, key: Bool)
    /// Open the window `with` for the saved board at `path`, as `openBoard` does, at the frame of the
    /// first window, whatever frame the board has, then close that window, which is no longer routing's.
    case replace(WindowID, with: WindowID, path: String, watch: WatchGeneration, key: Bool)
    /// Say on the window what came of what was asked from it, in place of what it said before.
    case say(WindowNews, on: WindowID)
}

/// Which windows the app shows and what each request does to them: one blank board at most, one
/// window per board, saved or temporary, and requests answered in the order their lookups end. Pure: it opens,
/// looks up and reads nothing itself, and is given each event as values. It never asks for the app
/// to be activated: a window is made key only when it comes of a request made in Tack while Tack is
/// active, never for a URL event, whatever is active.
public struct WindowRouting: Sendable {
    private enum Content: Sendable {
        /// The blank board.
        case blankBoard
        /// A saved board's window, at the board's path, links resolved.
        case board(BoardPath)
        /// The window of a temporary board this process holds.
        case draft(DraftID)
        /// A window saying why a URL event did nothing.
        case problem

        var isBlankBoard: Bool {
            if case .blankBoard = self { return true }
            return false
        }

        var isSavedBoard: Bool {
            if case .board = self { return true }
            return false
        }
    }

    /// A request a window was opened or asked to read again for, answered once the window shows a
    /// reading of its board.
    private struct Awaited: Sendable {
        let request: OpenRequest
        /// The window the request came from: none for a URL event.
        let from: WindowID?
        /// The blank board showing when the request was made, which its answer may close: none when none showed,
        /// or for the request of a save or a copy.
        let blankBoard: WindowID?
    }

    private struct Window: Sendable {
        let content: Content
        /// The window's watcher now: readings of any other change nothing.
        var watch: WatchGeneration?
        /// The requests waiting on the window's next good reading, oldest first.
        var awaited: [Awaited] = []
        /// The folder the window shows while its board has no problem, or the one last found at its path:
        /// another path reaching it is the same board.
        var folder: FileID?
        /// Whether the window has shown a reading of its board for a request.
        var presented = false
        /// The URL of the URL event the window opened for.
        let asked: URL?
        /// The save that led to the window, until the window shows the board saved.
        var saved: DraftSaved?
        /// Whether the window said that the board saved could not be read.
        var saysUnread = false
    }

    /// In bench mode no blank board, recovery, focus or recent board: only the boards asked for open.
    public let bench: Bool
    /// The windows open, in the order they opened.
    public private(set) var windows: [WindowID] = []
    private var contents: [WindowID: Window] = [:]
    /// The window of each saved board.
    private var boards: [BoardPath: WindowID] = [:]
    /// The window of each temporary board.
    private var drafts: [DraftID: WindowID] = [:]
    private var blankBoard: WindowID?
    /// Where a request not yet ended came from.
    private struct Asked: Sendable {
        /// The window it came from: none for a URL event, or for a command with no window open.
        var from: WindowID?
        /// A URL event's URL.
        let url: URL?
        /// The board picked from the recent boards.
        let recent: URL?
        /// The blank board showing when the request was made, which its answer may close: none when none showed.
        let blankBoard: WindowID?
        /// How to look it up again, nil for a request whose caller looks it up itself.
        var lookup: Lookup?
        /// The sheet the window it came from showed then, for a drop on a window that showed one, and the folder of its board.
        var sheet: SheetID?
        var folder: FileID?
        /// Whether the request led to work on a temporary board, which `ended` ends.
        var works = false

        /// Whether the request was made in Tack, which may then take the keyboard.
        var local: Bool { url == nil }
    }

    private enum Lookup: Sendable {
        case url(URL)
        case pick([OfferedItem])
        /// Dropped on the window the request came from.
        case drop([OfferedItem])
    }

    private var pending: [OpenRequest: Asked] = [:]
    /// The newest request made from each window: an older one from the same window does nothing but add its images.
    private var newest: [WindowID: OpenRequest] = [:]
    /// Whether the blank board AppKit asked for at launch waits on URLs being looked up.
    private var untitledWaits = false
    /// Whether the launch's blank board is to offer recovery: until it did, or a URL event came first.
    private var offersRecovery = true

    public init(bench: Bool) {
        self.bench = bench
    }

    /// The paths of the saved boards with a window, sorted.
    public var boardPaths: [String] {
        contents.values.compactMap { window in
            guard case .board(let board) = window.content else { return nil }
            return board.path
        }.sorted()
    }

    /// Whether readings of the watcher `watch` count for window `id`: no longer once another watcher
    /// replaced it or the window closed, so a reading still on its way then is dropped.
    public func isCurrent(_ watch: WatchGeneration, in id: WindowID) -> Bool {
        contents[id]?.watch == watch
    }

    /// AppKit asks for an untitled window: the app launched with no board to open. The blank board
    /// shows once no URL is being looked up and no window is open, with an offer to recover temporary
    /// boards unless a URL event came before it; asked again, it shows no second one.
    public mutating func untitled() -> [WindowEffect] {
        guard !bench else { return [] }
        untitledWaits = true
        return settleLaunch()
    }

    /// The Dock icon was clicked; `minimized` holds the windows minimized now. With no window open,
    /// the blank board shows; with every window minimized, the first opened comes back; otherwise
    /// nothing changes.
    public mutating func reopen(minimized: Set<WindowID>) -> [WindowEffect] {
        guard !bench else { return [] }
        guard let first = windows.first else {
            guard pending.isEmpty else { return [] }
            return [showBlankBoard()]
        }
        return windows.allSatisfy(minimized.contains) ? [.restore(first)] : []
    }

    /// New Board, in Tack: the blank board shows, key, beside the windows open, offering no recovery. With the
    /// blank board open, it comes to the front, key, back first when `minimized`, the windows minimized now,
    /// holds it. Nothing in bench mode.
    public mutating func newBoard(minimized: Set<WindowID>) -> [WindowEffect] {
        guard !bench else { return [] }
        guard let blankBoard else { return [showBlankBoard()] }
        return (minimized.contains(blankBoard) ? [.restore(blankBoard)] : []) + [.orderFront(blankBoard, key: true)]
    }

    /// A URL event asks to open `url`: Finder, `tack open` or another app.
    public mutating func request(_ url: URL) -> [WindowEffect] {
        let request = OpenRequest(origin: .urlEvent)
        pending[request] = Asked(from: nil, url: url, recent: nil, blankBoard: blankBoard, lookup: .url(url))
        offersRecovery = false
        return [.resolve(request, url)]
    }

    /// A drop on the window `window`, or a picker shown from it, is to be looked up: the app looks up
    /// the offer as `Resolution(_:on:drafts:)` does, then gives it to `resolved`.
    public mutating func offer(from window: WindowID) -> OpenRequest {
        guard let content = contents[window]?.content else { preconditionFailure("window \(window) is not open") }
        let request: OpenRequest
        switch content {
        case .blankBoard: request = OpenRequest(origin: .blankBoard)
        case .board, .draft, .problem: request = OpenRequest(origin: .boardWindow)
        }
        pending[request] = Asked(from: window, url: nil, recent: nil, blankBoard: blankBoard)
        newest[window] = request
        return request
    }

    /// `offer` was dropped on the window `window`, which showed `sheet` of the board in `folder`, as `offer(from:)` takes it.
    /// Gives the lookup to run off the main thread, then to give to `resolved`.
    mutating func drop(_ offer: [OfferedItem], on window: WindowID, showing sheet: SheetID?, in folder: FileID?) -> [WindowEffect] {
        let request = self.offer(from: window)
        pending[request]?.lookup = .drop(offer)
        pending[request]?.sheet = sheet
        pending[request]?.folder = folder
        return [.lookUp(request, offer, target(of: window))]
    }

    /// Whether something asked for from the window `window` is being looked up, or led to work that goes on.
    func isAsking(_ window: WindowID) -> Bool { pending.values.contains { $0.from == window } }

    /// Whether the window `window` takes what is pasted on it now: while nothing asked for from it is under way, and never in
    /// bench mode.
    func takesPaste(on window: WindowID) -> Bool {
        guard !bench, !isAsking(window) else { return false }
        return switch contents[window]?.content {
        case .blankBoard, .board, .draft: true
        case .problem, nil: false
        }
    }

    /// An image was pasted on the window `window`, as `offer(from:)` takes it. With nothing to look up, it leads to work at once,
    /// which goes on also when that window closed or made a newer request since.
    mutating func paste(on window: WindowID) -> OpenRequest {
        let request = offer(from: window)
        pending[request]?.works = true
        return request
    }

    /// The sheet the window showed when `request` was dropped on it; nil when it showed none.
    func sheet(of request: OpenRequest) -> SheetID? { pending[request]?.sheet }

    /// Whether what `request` leads to is still to be looked up, or given to `resolved`.
    func awaitsLookup(_ request: OpenRequest) -> Bool { pending[request]?.works == false }

    /// The requests whose lookup is still to be made, or given to `resolved`.
    var awaitingLookup: Set<OpenRequest> { Set(pending.filter { !$0.value.works }.keys) }

    /// The lookup of `request`, to run again as things are now: a drop is on what its window shows now.
    /// Nil when the request ended since.
    func lookUp(_ request: OpenRequest) -> WindowEffect? {
        guard let asked = pending[request], !asked.works, let lookup = asked.lookup else { return nil }
        switch lookup {
        case .url(let url): return .resolve(request, url)
        case .pick(let offer): return .lookUp(request, offer, .blankBoard)
        case .drop(let offer):
            guard let window = asked.from else { preconditionFailure("\(request) is a drop on no window") }
            return .lookUp(request, offer, target(of: window))
        }
    }

    /// Has `request`, which led to a temporary board that is saved by now, looked up again: at `board`,
    /// where the board is now, when given.
    mutating func lookUpAgain(_ request: OpenRequest, at board: URL? = nil) -> [WindowEffect] {
        let (asked, _) = working(request)
        pending[request]?.works = false
        if let board { pending[request]?.lookup = asked.local ? .pick([.url(board)]) : .url(board) }
        return lookUp(request).map { [$0] } ?? []
    }

    /// A command in Tack, from no window, leads to work on a temporary board at once, with nothing to look up.
    mutating func requestWork() -> OpenRequest {
        let request = OpenRequest(origin: .blankBoard)
        pending[request] = Asked(from: nil, url: nil, recent: nil, blankBoard: blankBoard, works: true)
        return request
    }

    /// What a drag of `offer` over the window `window` shows.
    func hint(for offer: [OfferedItem], over window: WindowID) -> DropHint {
        DropHint(offer, over: target(of: window))
    }

    /// What a drop on the window `window` is dropped on.
    private func target(of window: WindowID) -> DropTarget {
        switch contents[window]?.content {
        case .blankBoard: .blankBoard
        case .draft(let id): .draft(id)
        case .board: .savedBoard
        case .problem, nil: preconditionFailure("window \(window) takes no drop")
        }
    }

    /// What was picked in Tack, a board in the Open panel, from the window `window`, or with no window,
    /// nil, which a window closed since or a problem window counts as.
    /// Gives the lookup to run off the main thread, then to give to `resolved`.
    public mutating func pick(_ offer: [OfferedItem], from window: WindowID?) -> [WindowEffect] {
        pick(offer, from: window, recent: nil)
    }

    /// The board at `board` picked from the recent boards, as `pick` takes it: one no longer there
    /// leads to `.locate`.
    public mutating func pickRecent(_ board: URL, from window: WindowID?) -> [WindowEffect] {
        pick([.url(board)], from: window, recent: board)
    }

    private mutating func pick(_ offer: [OfferedItem], from window: WindowID?, recent: URL?) -> [WindowEffect] {
        let from: WindowID?
        let origin: OpenOrigin
        switch window.flatMap({ contents[$0]?.content }) {
        case .blankBoard: (from, origin) = (window, .blankBoard)
        case .board, .draft: (from, origin) = (window, .boardWindow)
        case .problem, nil: (from, origin) = (nil, .blankBoard)
        }
        let request = OpenRequest(origin: origin)
        pending[request] = Asked(from: from, url: nil, recent: recent, blankBoard: blankBoard, lookup: .pick(offer))
        if let from { newest[from] = request }
        // A pick starts a temporary board of its images wherever it was made, as the blank board does.
        return [.lookUp(request, offer, .blankBoard)]
    }

    /// Which of Save, Save As and zoom act on the key window `key`, nil when none is key: never on a
    /// window behind it, and no copy in bench mode, whose only windows are the boards asked for.
    public func menu(key: WindowID?) -> MenuEligibility {
        switch key.flatMap({ contents[$0]?.content }) {
        case .board: MenuEligibility(save: false, saveAs: !bench, zoom: true)
        case .draft: MenuEligibility(save: true, saveAs: true, zoom: true)
        case .blankBoard, .problem, nil: MenuEligibility(save: false, saveAs: false, zoom: false)
        }
    }

    /// What the request `request` leads to, looked up. `active` says whether Tack is active now, which
    /// only a request made in Tack takes the keyboard by. A request already answered, or never made,
    /// gives nothing, and so does one from a window that closed since or made a newer request, but images
    /// are added in spite of a newer one. One that leads to work on a temporary board goes on until `ended`.
    public mutating func resolved(_ request: OpenRequest, _ resolution: Resolution, active: Bool) -> [WindowEffect] {
        guard let asked = pending[request], !asked.works else { return [] }
        pending[request] = nil
        let (from, url) = (asked.from, asked.url)
        if let from, newest[from] != request, contents[from] == nil || !resolution.addsImages { return [] }
        let key = asked.local && active
        var effects: [WindowEffect]
        switch resolution.intent {
        case .open(let board):
            let awaited = Awaited(request: request, from: from, blankBoard: asked.blankBoard)
            let (window, shown) = show(BoardPath(path: board.path), in: resolution.folder, for: awaited, asked: url, key: key)
            effects = shown
            effects += closeFailedAttempts(at: url, leading: window)
        case .refused(let refusal):
            if let recent = asked.recent, refusal.isMissing {
                effects = [.locate(recent, message: "Can’t find \(quoted(recent.filePath)) at \(recent.filePath).", from: from)]
            } else if let from {
                effects = [.refuse(refusal, on: from)]
            } else {
                effects = showProblem(refusal.message, asked: url)
            }
        case .reuse(let id): effects = work(.show(id), for: request, asked)
        case .busy(let id): effects = work(.busy(id), for: request, asked)
        case .reopen(let id): effects = work(.reopen(id), for: request, asked)
        case .startDraft(let images): effects = work(.start(images), for: request, asked)
        case .addRound(let id, let images): effects = work(.add(id, images), for: request, asked)
        case .addToBoard(let images):
            guard let from else { preconditionFailure("\(request) adds to the board of no window") }
            if let sheet = asked.sheet, let folder = asked.folder {
                effects = [.add(images, sheet, in: folder, on: from)]
            } else {
                effects = [.refuse(.noSheetShown, on: from)]
            }
        }
        return effects + settleLaunch()
    }

    /// Shows the saved board at `path`, whose folder is `folder`, nil when not known, for the request `awaited`: the window it
    /// has reads it again and comes to the front, and one is opened when it has none, on the screen of the
    /// blank board when the request came from it. `url` is the URL of a URL event's request. Gives that window.
    private mutating func show(
        _ path: BoardPath, in folder: FileID?, for awaited: Awaited, asked url: URL?, key: Bool
    ) -> (WindowID, [WindowEffect]) {
        let watch = WatchGeneration()
        // Another path to the folder a window shows. A folder that moved since is not that window's any more: the window
        // reads the board at its own path.
        let sameFolder = folder.flatMap { folder in
            windows.first {
                guard let window = contents[$0], case .board(let path) = window.content, window.folder == folder else { return false }
                return (try? folder.confirmBoard(at: path.path)) != nil
            }
        }
        if let open = boards[path] ?? sameFolder {
            contents[open]?.watch = watch
            // The board at the path now, which need not be the one the window showed.
            contents[open]?.folder = folder
            contents[open]?.awaited.append(awaited)
            return (open, [.watchAgain(open, watch), .orderFront(open, key: key)])
        }
        let id = WindowID()
        add(id, Window(content: .board(path), watch: watch, awaited: [awaited], asked: url))
        boards[path] = id
        let screenOf = awaited.from.flatMap { contents[$0]?.content.isBlankBoard == true ? $0 : nil }
        return (id, [.openBoard(id, path: path.path, watch: watch, screenOf: screenOf, key: key)])
    }

    /// Shows the copy made at `board`, whose path has its links resolved, as a saved board asked for from
    /// Tack.
    mutating func openCopy(at board: URL, key: Bool) -> [WindowEffect] {
        let awaited = Awaited(request: OpenRequest(origin: .boardWindow), from: nil, blankBoard: nil)
        return show(BoardPath(path: board.filePath), in: nil, for: awaited, asked: nil, key: key).1
    }

    private mutating func work(_ work: DraftRequest, for request: OpenRequest, _ asked: Asked) -> [WindowEffect] {
        guard !bench else {
            return showProblem("Tack is running a benchmark, so it opens no temporary board.", asked: asked.url)
        }
        var asked = asked
        asked.works = true
        pending[request] = asked
        return [.draft(request, work)]
    }

    /// The temporary board `id`, at `path`, is held now, as `request` led to, and read by the watcher
    /// `watch`: it gets a window, also when the window that asked closed or made a newer request
    /// since. `active` is as `resolved` takes it.
    mutating func openDraft(
        _ id: DraftID, at path: String, watch: WatchGeneration, for request: OpenRequest, active: Bool
    ) -> [WindowEffect] {
        let (asked, current) = working(request)
        let window = WindowID()
        let awaited = Awaited(request: request, from: asked.from, blankBoard: asked.blankBoard)
        add(window, Window(content: .draft(id), watch: watch, awaited: [awaited], asked: asked.url))
        drafts[id] = window
        let screenOf = current ? asked.from.flatMap { contents[$0]?.content.isBlankBoard == true ? $0 : nil } : nil
        return [.openDraft(window, id, path: path, watch: watch, screenOf: screenOf, key: current && asked.local && active)]
            + closeFailedAttempts(at: asked.url, leading: window)
    }

    /// `request` led to the temporary board `id`, which has a window: the window reads its board again,
    /// under the watcher `watch`, and comes to the front. `active` is as `resolved` takes it.
    mutating func showDraft(_ id: DraftID, watch: WatchGeneration, for request: OpenRequest, active: Bool) -> [WindowEffect] {
        let (asked, current) = working(request)
        let window = window(of: id)
        contents[window]?.watch = watch
        contents[window]?.awaited.append(Awaited(request: request, from: asked.from, blankBoard: asked.blankBoard))
        return [.watchAgain(window, watch), .orderFront(window, key: current && asked.local && active)]
            + closeFailedAttempts(at: asked.url, leading: window)
    }

    /// The temporary board of the window `window`, or nil.
    func draft(in window: WindowID) -> DraftID? {
        guard case .draft(let id) = contents[window]?.content else { return nil }
        return id
    }

    /// The path of the saved board of the window `window`, or nil.
    func savedBoard(in window: WindowID) -> URL? {
        guard case .board(let path) = contents[window]?.content else { return nil }
        return URL(filePath: path.path)
    }

    /// The window of the temporary board `id`, held here.
    func window(of id: DraftID) -> WindowID {
        guard let window = drafts[id] else { preconditionFailure("temporary board \(id) has no window") }
        return window
    }

    /// The work `request` led to opened no temporary board, for the reason `refusal` gives: it is said on the
    /// window that asked, or, when a URL event asked or that window closed since, in a window of its own. When
    /// the window that asked made a newer request since, whose answer stands, only a folder left behind is
    /// said, in a window of its own.
    mutating func refuse(_ request: OpenRequest, _ refusal: OpeningRefusal) -> [WindowEffect] {
        let (asked, current) = working(request)
        if let from = asked.from, contents[from] != nil {
            if current { return [.say(.notOpened(refusal), on: from)] }
            guard case .notMade(.leftBehind) = refusal else { return [] }
        }
        return showProblem(refusal.message, asked: asked.url)
    }

    /// Says `news` on the window `window`, or, once that closed, in a window of its own.
    mutating func say(_ news: WindowNews, on window: WindowID) -> [WindowEffect] {
        if contents[window] != nil { return [.say(news, on: window)] }
        return news.message.map { showProblem($0) } ?? []
    }

    /// The temporary board `id` was saved, as `saved` says: its window gives way to the saved board's. A window
    /// already at that path showed a board that is there no more, and closes. The saved board's window goes on
    /// with the requests both waited on and those made from them.
    mutating func replaceDraft(_ id: DraftID, with saved: DraftSaved, key: Bool) -> [WindowEffect] {
        let draft = window(of: id)
        let path = BoardPath(path: saved.board.filePath)
        let displaced = boards[path]
        let (window, watch) = (WindowID(), WatchGeneration())
        var awaited = [Awaited(request: OpenRequest(origin: .boardWindow), from: nil, blankBoard: nil)]
        // The newest request made from the temporary board's window counts over the other window's, unless it
        // was answered.
        for left in [displaced, draft].compactMap(\.self) {
            awaited += contents[left]?.awaited ?? []
            for (request, asked) in pending where asked.from == left { pending[request]?.from = window }
            if let request = newest[left], pending[request] != nil { newest[window] = request }
            remove(left)
        }
        add(window, Window(content: .board(path), watch: watch, awaited: awaited, asked: nil, saved: saved))
        boards[path] = window
        // The displaced window closes first: the system keeps a window's frame under its board's path, for one
        // window at a time.
        return (displaced.map { [.close($0)] } ?? [])
            + [.replace(draft, with: window, path: path.path, watch: watch, key: key)]
            + (saved.folderLeft == nil ? [] : [.say(.saved(saved), on: window)])
    }

    /// Has the watcher `watch` read the board of the window `window` again.
    mutating func readAgain(_ window: WindowID, by watch: WatchGeneration) -> [WindowEffect] {
        contents[window]?.watch = watch
        return [.watchAgain(window, watch)]
    }

    /// The window of the temporary board `id` closes: the board is saved or in the Trash.
    mutating func closeDraft(_ id: DraftID) -> [WindowEffect] {
        let window = window(of: id)
        remove(window)
        return [.close(window)]
    }

    /// Where `request`, which led to work on a temporary board, came from, and whether it is current:
    /// the window that asked, if one did, is open and made no newer request.
    private func working(_ request: OpenRequest) -> (Asked, current: Bool) {
        guard let asked = pending[request], asked.works else { preconditionFailure("\(request) led to no work on a temporary board") }
        return (asked, asked.from.map { newest[$0] == request } ?? true)
    }

    /// The work on a temporary board that `request` led to ended, in a window, in words that say why
    /// not, or in nothing.
    mutating func ended(_ request: OpenRequest) -> [WindowEffect] {
        pending[request] = nil
        return settleLaunch()
    }

    /// A window, in front of the screen and never key, saying in `message` why the work a URL event
    /// asked for did nothing, as the app found doing it.
    public mutating func showProblem(_ message: String) -> [WindowEffect] {
        showProblem(message, asked: nil)
    }

    private mutating func showProblem(_ message: String, asked url: URL?) -> [WindowEffect] {
        let id = WindowID()
        add(id, Window(content: .problem, asked: url))
        return [.showProblem(id, message)]
    }

    /// Window `id` applied a reading of its board by the watcher `watch`; `status` is the window's
    /// BoardStatus after it. A board just saved that cannot be read is said to be saved, and why it is not
    /// shown. The requests the window waits on are answered once the reading is good,
    /// of the folder shown, with no problem, and the board shown is the board read: then the blank board
    /// closes when answering one of them closes it, as `closes` says, and a saved board goes into
    /// recents, outside bench mode. A reading of another watcher, or with no request waiting, gives
    /// nothing.
    public mutating func read(_ reading: Result<BoardSnapshot, TackError>, by watch: WatchGeneration, in id: WindowID, status: BoardStatus) -> [WindowEffect] {
        guard var window = contents[id], window.watch == watch else { return [] }
        defer { contents[id] = window }
        window.folder = status.problem == nil ? status.shown?.folderID : nil
        if let saved = window.saved, case .failure(let error) = reading {
            window.saysUnread = true
            return [.say(.notReopened(saved, error), on: id)]
        }
        guard !window.awaited.isEmpty, case .success(let snapshot) = reading, status.problem == nil,
              let shown = status.shown, shown.folderID == snapshot.folderID, shown.board == snapshot.board
        else { return [] }
        let answered = window.awaited
        window.awaited = []
        window.presented = true
        var effects: [WindowEffect] = []
        if let saved = window.saved, window.saysUnread { effects.append(.say(.saved(saved), on: id)) }
        window.saved = nil
        window.saysUnread = false
        if let blankBoard, answered.contains(where: { closes(blankBoard, answering: $0) }) {
            effects.append(.close(blankBoard))
            remove(blankBoard)
        }
        if case .board(let path) = window.content, !bench {
            effects.append(.noteRecent(URL(filePath: path.path)))
        }
        return effects
    }

    /// Whether answering `awaited` closes the blank board `blankBoard`: only a request made while that blank board
    /// showed does, and not while the blank board's own newest request is another one still being looked up, worked
    /// on or awaited in a window: closing the blank board would drop that request, or open its board away from the
    /// blank board's frame.
    private func closes(_ blankBoard: WindowID, answering awaited: Awaited) -> Bool {
        guard awaited.blankBoard == blankBoard else { return false }
        guard let own = newest[blankBoard], own != awaited.request else { return true }
        return pending[own] == nil && !contents.values.contains { $0.awaited.contains { $0.request == own } }
    }

    /// The window `id` closed: the requests made from it do nothing now. Closing the last window
    /// opens none in its place. A close given again, or of a window that another replaced, changes
    /// nothing else.
    public mutating func closed(_ id: WindowID) -> [WindowEffect] {
        remove(id)
        return []
    }

    private mutating func add(_ id: WindowID, _ window: Window) {
        windows.append(id)
        contents[id] = window
    }

    private mutating func remove(_ id: WindowID) {
        guard let window = contents.removeValue(forKey: id) else { return }
        windows.removeAll { $0 == id }
        newest[id] = nil
        // Work on a temporary board goes on without the window that asked for it.
        pending = pending.filter { $0.value.from != id || $0.value.works }
        switch window.content {
        case .blankBoard: blankBoard = nil
        case .board(let path): if boards[path] == id { boards[path] = nil }
        case .draft(let draft): drafts[draft] = nil
        case .problem: break
        }
    }

    /// Closes the windows that an earlier URL event for `url` opened at another path, as a lookup
    /// that could not resolve a link leaves one, and that never showed a board: `url` leads to the
    /// window `board` now, of a saved or a temporary board. None for a request that names no URL, nil.
    private mutating func closeFailedAttempts(at url: URL?, leading board: WindowID) -> [WindowEffect] {
        guard let url else { return [] }
        let failed = windows.filter { id in
            guard id != board, let window = contents[id] else { return false }
            return window.content.isSavedBoard && window.asked == url && !window.presented
        }
        for id in failed { remove(id) }
        return failed.map(WindowEffect.close)
    }

    private mutating func showBlankBoard() -> WindowEffect {
        let id = WindowID()
        add(id, Window(content: .blankBoard, asked: nil))
        blankBoard = id
        return .showBlankBoard(id, key: true)
    }

    /// Shows the blank board the launch asked for once no URL is being looked up, unless a window
    /// opened meanwhile.
    private mutating func settleLaunch() -> [WindowEffect] {
        guard untitledWaits, pending.isEmpty else { return [] }
        untitledWaits = false
        guard windows.isEmpty else { return [] }
        let shown = showBlankBoard()
        guard offersRecovery else { return [shown] }
        offersRecovery = false
        return [shown, .offerRecovery]
    }
}

/// Which commands act on the key window.
public struct MenuEligibility: Equatable, Sendable {
    public let save: Bool
    public let saveAs: Bool
    public let zoom: Bool

    public init(save: Bool, saveAs: Bool, zoom: Bool) {
        self.save = save
        self.saveAs = saveAs
        self.zoom = zoom
    }
}

/// A board in the recent boards menus.
public struct RecentBoard: Equatable, Sendable {
    public let url: URL
    /// Its name, with its folder's name beside a name another entry shares.
    public let title: String
    /// Its path.
    public let help: String

    public init(url: URL, title: String, help: String) {
        self.url = url
        self.title = title
        self.help = help
    }
}

/// The recent boards menus, built from the system's recent documents each time one opens.
public enum RecentBoards {
    /// The one item, disabled, of a menu with no recent board.
    public static let emptyTitle = "No recent boards"

    /// The boards of `urls`, those whose name ends in .tack, newest first, each path once, by the bytes
    /// of its path: the system's list as it is.
    public static func list(_ urls: [URL]) -> [RecentBoard] {
        var seen: Set<BoardPath> = []
        let unique = urls.filter { $0.pathExtension == "tack" && seen.insert(BoardPath(path: $0.filePath)).inserted }
        let names = unique.map(\.lastPathComponent)
        return unique.map { url in
            let name = url.lastPathComponent
            let shared = names.filter { $0 == name }.count > 1
            let title = shared ? "\(name) — \(url.deletingLastPathComponent().lastPathComponent)" : name
            return RecentBoard(url: url, title: title, help: url.filePath)
        }
    }
}

extension DropRefusal {
    /// Whether nothing is at the path offered, or its folder is gone.
    fileprivate var isMissing: Bool {
        switch self {
        case .lookup(_, let errno): errno == ENOENT || errno == ENOTDIR
        case .board(.boardNotFound): true
        default: false
        }
    }
}
