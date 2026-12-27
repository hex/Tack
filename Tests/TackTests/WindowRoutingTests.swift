import Darwin
import Foundation
import ImageIO
import Synchronization
@testable import TackCore
@testable import TackViewer
import Testing

extension Array where Element == WindowEffect {
    /// The blank board these effects show, or nil.
    fileprivate var shownBlankBoard: WindowID? {
        for case .showBlankBoard(let id, _) in self { return id }
        return nil
    }

    /// The request of effects that are one URL to look up and nothing else, or nil.
    fileprivate var onlyResolve: OpenRequest? {
        guard count == 1, case .resolve(let request, _) = self[0] else { return nil }
        return request
    }

    /// The window and watcher of the one saved board these effects open, or nil.
    fileprivate var openedBoard: (WindowID, WatchGeneration)? {
        for case .openBoard(let id, _, let watch, _, _) in self { return (id, watch) }
        return nil
    }

    /// The window of the one problem window these effects make, or nil.
    fileprivate var problemWindow: WindowID? {
        for case .showProblem(let id, _) in self { return id }
        return nil
    }
}

/// Two boards made with tack new, an image, and a store holding a temporary board whose lease is let
/// go, as a crash leaves one, in one folder.
private struct RoutingFixture {
    let folder: TemporaryFolder
    let store: DraftStore
    /// The temporary board a crash left, which a launch never opens by itself.
    let recoverable: DraftID

    init() throws {
        folder = try TemporaryFolder()
        #expect(try tack("new", "A.tack", in: folder).status == 0)
        #expect(try tack("new", "B.tack", in: folder).status == 0)
        try writeImage(folder.path("a.png"), width: 3, height: 2, shade: 1)
        store = DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
        // The draft lets its lease go when the value goes, at the end of this statement.
        recoverable = try store.createDraft([ImportRequest(source: folder.url.appending(path: "a.png"), label: nil)]).draft.id
    }

    func url(_ name: String) -> URL { folder.url.appending(path: name) }

    /// The store, with no temporary board held by this process.
    var drafts: DraftOwnership { DraftOwnership(store: store, held: []) }

    /// Looks up a URL event's URL as the app does off the main thread.
    func lookUp(_ url: URL) -> Resolution { Resolution(url, drafts: drafts) }

    /// Looks up an offer on `target` as the app does off the main thread.
    func lookUp(_ offer: [OfferedItem], on target: DropTarget) -> Resolution { Resolution(offer, on: target, drafts: drafts) }
}

@Test("T1: a normal launch shows one blank board and offers recovery once, opening no temporary board; repeated callbacks and Dock clicks while it shows make nothing; the last window closed leaves none until a Dock click, and two clicks show one blank board; a board opened then closes the blank board once its window shows it; a Dock click restores the first of the windows when all are minimized and makes nothing while one shows")
func launchAndReopen() throws {
    let fixture = try RoutingFixture()
    var routing = WindowRouting(bench: false)

    let launched = routing.untitled()
    let blankBoard = try #require(launched.shownBlankBoard)
    #expect(launched == [.showBlankBoard(blankBoard, key: true), .offerRecovery])
    #expect(routing.untitled() == [])
    #expect(routing.reopen(minimized: []) == [])
    #expect(routing.windows == [blankBoard])

    #expect(routing.closed(blankBoard) == [])
    #expect(routing.windows == [])
    let reopened = routing.reopen(minimized: [])
    let second = try #require(reopened.shownBlankBoard)
    #expect(second != blankBoard)
    #expect(reopened == [.showBlankBoard(second, key: true)])
    #expect(routing.reopen(minimized: []) == [])
    #expect(routing.untitled() == [])

    // An external open closes the blank board once its window shows the board.
    let request = try #require(routing.request(fixture.url("A.tack")).onlyResolve)
    let opened = routing.resolved(request, fixture.lookUp(fixture.url("A.tack")), active: true)
    let (a, watch) = try #require(opened.openedBoard)
    #expect(opened == [.openBoard(a, path: fixture.folder.path("A.tack"), watch: watch, screenOf: nil, key: false)])
    #expect(routing.windows == [second, a])
    var shownA = ShownBoard(a, watch)
    let readingA = try readings(of: fixture.folder.path("A.tack"))[0]
    #expect(shownA.show(readingA, &routing) == [.close(second), .noteRecent(URL(filePath: fixture.folder.path("A.tack")))])
    #expect(routing.windows == [a])

    #expect(routing.closed(second) == [])
    #expect(routing.reopen(minimized: [a]) == [.restore(a)])
    #expect(routing.reopen(minimized: []) == [])
    let other = try #require(routing.request(fixture.url("B.tack")).onlyResolve)
    let b = try #require(routing.resolved(other, fixture.lookUp(fixture.url("B.tack")), active: true).openedBoard).0
    #expect(routing.reopen(minimized: [b, a]) == [.restore(a)])
    #expect(routing.reopen(minimized: [b]) == [])
    #expect(routing.windows == [a, b])
    // The temporary board a crash left is still there and still free: nothing reopened it.
    _ = try fixture.store.openDraft(fixture.recoverable)
}

@Test("T1: New Board shows one blank board, key, beside the windows open, and offers no recovery; asked again, it brings that blank board to the front, key, back first when it is minimized, and shows no second; once that blank board closed it shows another; in bench mode it does nothing")
func newBoardShowsOneBlankBoard() throws {
    let fixture = try RoutingFixture()
    var routing = WindowRouting(bench: false)
    let request = try #require(routing.request(fixture.url("A.tack")).onlyResolve)
    let a = try #require(routing.resolved(request, fixture.lookUp(fixture.url("A.tack")), active: true).openedBoard).0

    let shown = routing.newBoard(minimized: [])
    let blankBoard = try #require(shown.shownBlankBoard)
    #expect(shown == [.showBlankBoard(blankBoard, key: true)])
    #expect(routing.windows == [a, blankBoard])
    #expect(routing.newBoard(minimized: []) == [.orderFront(blankBoard, key: true)])
    #expect(routing.newBoard(minimized: [a]) == [.orderFront(blankBoard, key: true)])
    #expect(routing.newBoard(minimized: [a, blankBoard]) == [.restore(blankBoard), .orderFront(blankBoard, key: true)])
    #expect(routing.windows == [a, blankBoard])

    #expect(routing.closed(blankBoard) == [])
    let again = routing.newBoard(minimized: [])
    let second = try #require(again.shownBlankBoard)
    #expect(second != blankBoard)
    #expect(again == [.showBlankBoard(second, key: true)])
    #expect(routing.windows == [a, second])

    var bench = WindowRouting(bench: true)
    #expect(bench.newBoard(minimized: []) == [])
    #expect(bench.windows == [])
}

@Test("T3: Save and Save As leave the blank board open: the board saved, in the window that takes the temporary board's place, and a copy, of a temporary board or a saved one, show their boards and the blank board stays")
func savesLeaveTheBlankBoard() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let first = try app.launch()
    let window = try #require(app.run(app.routing.drop([.url(fixture.url("a.png"))], on: first)).openedDraft).window
    #expect(try app.read(window) == [.window(.close(first))])
    let blankBoard = try #require(app.run(app.routing.newBoard(minimized: [])).shownBlankBoard)

    let c = fixture.url("C.tack")
    let windowC = try #require(app.run(app.routing.copy(window, to: c)).openedBoard).window
    #expect(try app.read(windowC) == [.window(.noteRecent(c))])
    let c2 = fixture.url("C2.tack")
    let windowC2 = try #require(app.run(app.routing.copy(windowC, to: c2)).openedBoard).window
    #expect(try app.read(windowC2) == [.window(.noteRecent(c2))])
    let s = fixture.url("S.tack")
    guard case .window(.replace(window, let windowS, _, _, _))? = app.run(app.routing.save(window, to: s)).first else {
        Issue.record("no window of S took the temporary board's place")
        return
    }
    #expect(try app.read(windowS) == [.window(.noteRecent(s))])
    #expect(app.routing.windows == [blankBoard, windowC, windowC2, windowS])
}

@Test("T2: a board that opens elsewhere while the blank board's own drop is still to be answered leaves the blank board, while the drop is looked up, while its temporary board is made and once that board's window opened; the drop then ends as before: its board opens at the blank board's frame, key, and the blank board closes as the board shows")
func blankBoardWaitsForItsOwnDrop() throws {
    let fixture = try HeldDraftsFixture()
    let a = fixture.url("A.tack")
    for stage in ["looked up", "made", "opened"] {
        let app = try AppDriver(fixture)
        let blankBoard = try app.launch()
        var dropped = app.routing.drop([.url(fixture.url("a.png"))], on: blankBoard)
        if stage != "looked up" { dropped = app.lookUp(dropped) }
        var opened: [AppEffect] = []
        var made: [WindowID] = []
        if stage == "opened" {
            opened = app.run(dropped)
            made = [try #require(opened.openedDraft, "\(stage)").window]
            dropped = []
        }

        let windowA = try #require(app.run(app.routing.request(a)).openedBoard, "\(stage)").window
        #expect(try app.read(windowA) == [.window(.noteRecent(a))], "\(stage)")
        #expect(app.routing.windows == [blankBoard] + made + [windowA], "\(stage)")

        if stage != "opened" { opened = app.run(dropped) }
        let (window, draft, watch) = try #require(opened.openedDraft, "\(stage)")
        let path = fixture.boardURL(draft).filePath
        #expect(opened == [.window(.openDraft(window, draft, path: path, watch: watch, screenOf: blankBoard, key: true))], "\(stage)")
        #expect(try app.read(window) == [.window(.close(blankBoard))], "\(stage)")
        #expect(app.routing.windows == (stage == "opened" ? [window, windowA] : [windowA, window]), "\(stage)")
    }
}

@Test("T1: a board asked for before the blank board showed leaves the blank board as its window shows it: New Board while the board is looked up, or once its window opened, or after a blank board showing when it was asked for closed, shows a blank board that stays")
func blankBoardOutlastsEarlierRequests() throws {
    let fixture = try RoutingFixture()
    let a = fixture.folder.path("A.tack")
    let reading = try readings(of: a)[0]
    for since in ["looked up", "opened", "asked while another blank board showed"] {
        var routing = WindowRouting(bench: false)
        var earlier: WindowID?
        if since == "asked while another blank board showed" {
            let shown = try #require(routing.untitled().shownBlankBoard)
            earlier = shown
        }
        let request = try #require(routing.request(fixture.url("A.tack")).onlyResolve, "\(since)")
        if let earlier { #expect(routing.closed(earlier) == [], "\(since)") }
        var opened: [WindowEffect] = []
        if since == "opened" { opened = routing.resolved(request, fixture.lookUp(fixture.url("A.tack")), active: true) }
        let blankBoard = try #require(routing.newBoard(minimized: []).shownBlankBoard, "\(since)")
        if since != "opened" { opened = routing.resolved(request, fixture.lookUp(fixture.url("A.tack")), active: true) }
        let (window, watch) = try #require(opened.openedBoard, "\(since)")
        var shown = ShownBoard(window, watch)
        #expect(shown.show(reading, &routing) == [.noteRecent(URL(filePath: a))], "\(since)")
        #expect(routing.windows == (since == "opened" ? [window, blankBoard] : [blankBoard, window]), "\(since)")
    }
}

@Test("T1: a URL received before the untitled callback, or while that callback waits on one being looked up, opens its board alone: no blank board, no recovery, never key; an external open after the blank board shows closes it once its window shows the board; a URL or an offer naming another host, or not a file, opens nothing here, and an ordinary local URL and localhost do; in bench mode only the board asked for opens")
func launchWithURLs() throws {
    let fixture = try RoutingFixture()
    let a = fixture.folder.path("A.tack")
    let b = fixture.folder.path("B.tack")

    var routing = WindowRouting(bench: false)
    let first = try #require(routing.request(fixture.url("A.tack")).onlyResolve)
    #expect(first.origin == .urlEvent)
    #expect(routing.untitled() == [])
    let second = try #require(routing.request(fixture.url("B.tack")).onlyResolve)
    let openedA = routing.resolved(first, fixture.lookUp(fixture.url("A.tack")), active: true)
    let (windowA, watchA) = try #require(openedA.openedBoard)
    #expect(openedA == [.openBoard(windowA, path: a, watch: watchA, screenOf: nil, key: false)])
    let openedB = routing.resolved(second, fixture.lookUp(fixture.url("B.tack")), active: true)
    let (windowB, watchB) = try #require(openedB.openedBoard)
    #expect(openedB == [.openBoard(windowB, path: b, watch: watchB, screenOf: nil, key: false)])
    #expect(routing.untitled() == [])
    #expect(routing.windows == [windowA, windowB])

    // The blank board shown first stays while an external open's window opens, and closes once that window
    // shows the board, below.
    var shown = WindowRouting(bench: false)
    let blankBoard = try #require(shown.untitled().shownBlankBoard)
    let later = try #require(shown.request(fixture.url("A.tack")).onlyResolve)
    let (external, externalWatch) = try #require(shown.resolved(later, fixture.lookUp(fixture.url("A.tack")), active: true).openedBoard)
    #expect(shown.windows == [blankBoard, external])

    // Another host's file at the path of a board here, another host's image, and a web address.
    let foreignBoard = URL(string: "file://elsewhere.example\(fixture.url("A.tack").path(percentEncoded: true))")!
    let foreignImage = URL(string: "file://elsewhere.example\(fixture.url("a.png").path(percentEncoded: true))")!
    let web = URL(string: "https://example.com/A.tack")!
    for url in [foreignBoard, foreignImage, web] {
        let request = try #require(shown.request(url).onlyResolve)
        let refused = shown.resolved(request, fixture.lookUp(url), active: true)
        let problem = try #require(refused.problemWindow, "\(url)")
        #expect(refused == [.showProblem(problem, "Drop files from Finder. Save the image to disk first.")], "\(url)")
        #expect(shown.closed(problem) == [])
        let offer = shown.offer(from: blankBoard)
        #expect(offer.origin == .blankBoard)
        #expect(shown.resolved(offer, fixture.lookUp([.url(url)], on: .blankBoard), active: true) == [.refuse(.filesOnly, on: blankBoard)], "\(url)")
    }
    #expect(shown.windows == [blankBoard, external])
    var shownExternal = ShownBoard(external, externalWatch)
    #expect(shownExternal.show(try readings(of: a)[0], &shown) == [.close(blankBoard), .noteRecent(URL(filePath: a))])
    #expect(shown.windows == [external])
    // An ordinary local URL and localhost name this machine.
    var fresh = WindowRouting(bench: false)
    let freshBlankBoard = try #require(fresh.untitled().shownBlankBoard)
    let localhost = URL(string: "file://localhost\(fixture.url("B.tack").path(percentEncoded: true))")!
    let local = try #require(fresh.request(localhost).onlyResolve)
    let openedLocal = fresh.resolved(local, fixture.lookUp(localhost), active: true)
    let (windowLocal, watchLocal) = try #require(openedLocal.openedBoard)
    #expect(openedLocal == [.openBoard(windowLocal, path: b, watch: watchLocal, screenOf: nil, key: false)])
    // A board picked from the blank board opens at the blank board's frame, key while Tack is active.
    let picked = fresh.offer(from: freshBlankBoard)
    let openedPicked = fresh.resolved(picked, fixture.lookUp([.url(fixture.url("A.tack"))], on: .blankBoard), active: true)
    let (windowPicked, watchPicked) = try #require(openedPicked.openedBoard)
    #expect(openedPicked == [.openBoard(windowPicked, path: a, watch: watchPicked, screenOf: freshBlankBoard, key: true)])
    #expect(fresh.windows == [freshBlankBoard, windowLocal, windowPicked])

    // Bench mode: no blank board, no recovery, no focus, only the board asked for.
    var bench = WindowRouting(bench: true)
    #expect(bench.untitled() == [])
    #expect(bench.reopen(minimized: []) == [])
    let benchRequest = try #require(bench.request(fixture.url("A.tack")).onlyResolve)
    #expect(bench.untitled() == [])
    let openedBench = bench.resolved(benchRequest, fixture.lookUp(fixture.url("A.tack")), active: true)
    let (windowBench, watchBench) = try #require(openedBench.openedBoard)
    #expect(openedBench == [.openBoard(windowBench, path: a, watch: watchBench, screenOf: nil, key: false)])
    #expect(bench.reopen(minimized: []) == [])
    #expect(bench.windows == [windowBench])
    #expect(bench.menu(key: windowBench) == MenuEligibility(save: false, saveAs: false, zoom: true))
}

@Test("T1: a URL event or an offer that leads to a temporary board goes to the temporary boards, as BoardIntake says, and opens no window of routing's own: one nobody holds is to be reopened, one another lease holds is busy, and images on the blank board start one; a launch reopens none by itself")
func temporaryBoardRequests() throws {
    let fixture = try RoutingFixture()
    let id = fixture.recoverable
    let board = fixture.store.root.appending(path: id.rawValue).appending(path: DraftStore.boardName, directoryHint: .isDirectory)
    var routing = WindowRouting(bench: false)
    let blankBoard = try #require(routing.untitled().shownBlankBoard)

    let reopen = try #require(routing.request(board).onlyResolve)
    #expect(routing.resolved(reopen, fixture.lookUp(board), active: true) == [.draft(reopen, .reopen(id))])
    let held = try fixture.store.openDraft(id)
    let busy = try #require(routing.request(board).onlyResolve)
    #expect(routing.resolved(busy, fixture.lookUp(board), active: true) == [.draft(busy, .busy(id))])
    withExtendedLifetime(held) {}
    // The app says so in a window of its own, which routing names and keeps.
    let said = routing.showProblem(DraftRequest.busyMessage)
    let problem = try #require(said.problemWindow)
    #expect(said == [.showProblem(problem, "This temporary board is open in another copy of Tack.")])
    #expect(routing.windows == [blankBoard, problem])
    #expect(routing.closed(problem) == [])

    let images = [fixture.url("a.png"), fixture.url("a.png")]
    let start = routing.offer(from: blankBoard)
    let requests = images.map { ImportRequest(source: $0, label: nil) }
    #expect(routing.resolved(start, fixture.lookUp(images.map { .url($0) }, on: .blankBoard), active: true) == [.draft(start, .start(requests))])
    #expect(routing.windows == [blankBoard])
}

extension Array where Element == WindowEffect {
    /// The watcher of effects that read window `id` again and bring it to the front, key when `key`, and nothing else, or nil.
    fileprivate func watchedAgain(_ id: WindowID, key: Bool) -> WatchGeneration? {
        guard count == 2, case .watchAgain(id, let watch) = self[0], self[1] == .orderFront(id, key: key) else { return nil }
        return watch
    }
}

/// Two boards named review.tack in two folders, a link to the first, a board whose board.json has a
/// round of no columns, and a store of temporary boards, in one folder.
private struct RegistryFixture {
    let folder: TemporaryFolder
    let store: DraftStore

    init() throws {
        folder = try TemporaryFolder()
        for name in ["one", "two"] {
            try FileManager.default.createDirectory(atPath: folder.path(name), withIntermediateDirectories: false)
            #expect(try tack("new", "\(name)/review.tack", in: folder).status == 0)
        }
        try #require(symlink(folder.path("one/review.tack"), folder.path("pick")) == 0)
        #expect(try tack("new", "X.tack", in: folder).status == 0)
        try Data(#"{"format": 2, "revision": 1, "rounds": [{"id": "r-00000000-0000-4000-8000-000000000001", "columns": 0, "panels": []}], "marks": []}"#.utf8)
            .write(to: folder.url.appending(path: "X.tack/board.json"))
        store = DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
    }

    func url(_ name: String) -> URL { folder.url.appending(path: name) }

    var drafts: DraftOwnership { DraftOwnership(store: store, held: []) }

    /// Asks for a URL event's URL and gives back what its lookup leads to.
    func open(_ name: String, _ routing: inout WindowRouting, active: Bool) throws -> [WindowEffect] {
        let request = try #require(routing.request(url(name)).onlyResolve)
        return routing.resolved(request, Resolution(url(name), drafts: drafts), active: active)
    }

    /// Runs the one lookup `effects` ask for, as the app does off the main thread, and gives what
    /// routing makes of it.
    func choose(_ effects: [WindowEffect], _ routing: inout WindowRouting, active: Bool) -> [WindowEffect] {
        guard effects.count == 1, case .lookUp(let request, let offer, let target) = effects[0] else {
            Issue.record("not one lookup: \(effects)")
            return []
        }
        return routing.resolved(request, Resolution(offer, on: target, drafts: drafts), active: active)
    }

    /// Picks `name` from `window`, as Open Board... does.
    func pick(_ name: String, from window: WindowID, _ routing: inout WindowRouting) -> (OpenRequest, Resolution) {
        (routing.offer(from: window), Resolution([.url(url(name))], on: .blankBoard, drafts: drafts))
    }
}

@Test("T2: a saved board has one window: a link to it leads to its window, which reads it again and comes to the front, never key for a URL event though Tack is active; a board that cannot be read refuses a request from the blank board, which stays, and opens a window of its own for a URL event; a request from the blank board that a newer one replaced, or whose blank board closed, does nothing; a window's close removes only itself")
func boardRegistry() throws {
    let fixture = try RegistryFixture()
    let a = fixture.folder.path("one/review.tack")
    let b = fixture.folder.path("two/review.tack")
    let x = fixture.folder.path("X.tack")
    var routing = WindowRouting(bench: false)
    let blankBoard = try #require(routing.untitled().shownBlankBoard)

    let openedA = try fixture.open("one/review.tack", &routing, active: true)
    let (windowA, watchA) = try #require(openedA.openedBoard)
    #expect(openedA == [.openBoard(windowA, path: a, watch: watchA, screenOf: nil, key: false)])
    let again = try fixture.open("pick", &routing, active: true)
    let watchAgain = try #require(again.watchedAgain(windowA, key: false))
    #expect(watchAgain != watchA)
    let openedB = try fixture.open("two/review.tack", &routing, active: true)
    let windowB = try #require(openedB.openedBoard).0
    #expect(routing.boardPaths == [a, b])
    #expect(routing.windows == [blankBoard, windowA, windowB])

    // X refuses the blank board's request with BoardFolder's reason, and the blank board stays; a URL event
    // for X opens a window of its own, which shows why it cannot be read.
    let (pickX, lookedUpX) = fixture.pick("X.tack", from: blankBoard, &routing)
    let unreadable = TackError.malformedBoard(file: fixture.folder.path("X.tack/board.json"), at: ".rounds[0].columns", problem: "expected a whole number of at least 1, found 0")
    #expect(routing.resolved(pickX, lookedUpX, active: true) == [.refuse(.board(unreadable), on: blankBoard)])
    let openedX = try fixture.open("X.tack", &routing, active: true)
    let (windowX, watchX) = try #require(openedX.openedBoard)
    #expect(openedX == [.openBoard(windowX, path: x, watch: watchX, screenOf: nil, key: false)])
    #expect(routing.windows == [blankBoard, windowA, windowB, windowX])

    // A, then B, picked from the blank board; Tack is not active once B's lookup ends. A's lookup ends
    // last, after B replaced it: it does nothing.
    let (pickA, lookedUpA) = fixture.pick("one/review.tack", from: blankBoard, &routing)
    let (pickB, lookedUpB) = fixture.pick("two/review.tack", from: blankBoard, &routing)
    #expect(try #require(routing.resolved(pickB, lookedUpB, active: false).watchedAgain(windowB, key: false)) != WatchGeneration())
    #expect(routing.resolved(pickA, lookedUpA, active: true) == [])
    #expect(routing.resolved(pickB, lookedUpB, active: true) == [])
    // A request from the blank board whose blank board closed before its lookup ended does nothing.
    let (late, lookedUpLate) = fixture.pick("one/review.tack", from: blankBoard, &routing)
    #expect(routing.closed(blankBoard) == [])
    #expect(routing.resolved(late, lookedUpLate, active: true) == [])

    // A closed and opened again: the first window's close, given again late, leaves the second.
    #expect(routing.closed(windowA) == [])
    // X.tack sorts before one/ and two/: capital letters come first.
    #expect(routing.boardPaths == [x, b])
    let reopenedA = try #require(try fixture.open("pick", &routing, active: true).openedBoard).0
    #expect(reopenedA != windowA)
    #expect(routing.closed(windowA) == [])
    #expect(routing.boardPaths == [x, a, b])
    #expect(try #require(try fixture.open("one/review.tack", &routing, active: false).watchedAgain(reopenedA, key: false)) != WatchGeneration())
    #expect(routing.windows == [windowB, windowX, reopenedA])
}

/// The readings a watcher of the board at `path` gives until `count` have come, each as the
/// watcher's own queue delivered it; the watcher is stopped before this returns.
private func readings(of path: String, count: Int = 1) throws -> [Result<BoardSnapshot, TackError>] {
    let collected = Mutex<[Result<BoardSnapshot, TackError>]>([])
    let arrived = DispatchSemaphore(value: 0)
    let watcher = BoardWatcher(boardAt: URL(filePath: path)) { reading in
        collected.withLock { $0.append(reading) }
        arrived.signal()
    }
    for _ in 0..<count {
        try #require(arrived.wait(timeout: .now() + 10) == .success, "no reading of \(path) within 10 s")
    }
    watcher.stop()
    return collected.withLock { Array($0.prefix(count)) }
}

/// A window's board as BoardWindowController keeps it: a reading of its watcher now is applied to
/// its BoardStatus, then given to routing with the status after; a reading of a watcher replaced
/// since is given to routing as it is, and applied to nothing.
private struct ShownBoard {
    let id: WindowID
    var watch: WatchGeneration
    var status = BoardStatus()

    init(_ id: WindowID, _ watch: WatchGeneration) {
        self.id = id
        self.watch = watch
    }

    mutating func show(_ reading: Result<BoardSnapshot, TackError>, by watch: WatchGeneration? = nil, _ routing: inout WindowRouting) -> [WindowEffect] {
        let watch = watch ?? self.watch
        if watch == self.watch { _ = status.apply(reading) }
        return routing.read(reading, by: watch, in: id, status: status)
    }
}

@Test("T2: a request is answered once its window shows a reading of its board, and one from the blank board then closes the blank board unless a newer request from it came since; a reading of a watcher replaced since, or given again, changes nothing; a path that reaches an open board's folder another way leads to its window; a URL whose lookup failed, opening a window that never showed a board, closes that window once it leads to the board")
func presentedRequests() throws {
    let fixture = try RegistryFixture()
    let a = fixture.folder.path("one/review.tack")
    let b = fixture.folder.path("two/review.tack")

    // B picked from the blank board once Tack is not active: no key, and the blank board closes as B shows.
    var routing = WindowRouting(bench: false)
    let blankBoard = try #require(routing.untitled().shownBlankBoard)
    let (pickB, lookedUpB) = fixture.pick("two/review.tack", from: blankBoard, &routing)
    let openedB = routing.resolved(pickB, lookedUpB, active: false)
    let (windowB, watchB) = try #require(openedB.openedBoard)
    #expect(openedB == [.openBoard(windowB, path: b, watch: watchB, screenOf: blankBoard, key: false)])
    #expect(routing.isCurrent(watchB, in: windowB))
    var shownB = ShownBoard(windowB, watchB)
    let readingB = try readings(of: b)[0]
    #expect(shownB.show(readingB, &routing) == [.close(blankBoard), .noteRecent(URL(filePath: b))])
    #expect(shownB.show(readingB, &routing) == [])
    #expect(routing.windows == [windowB])
    #expect(routing.closed(blankBoard) == [])

    // B picked from the blank board, then a URL event for B before its window shows it: the reading of the
    // watcher the URL event started answers both, so the blank board still closes.
    var overlapping = WindowRouting(bench: false)
    let overlappingBlankBoard = try #require(overlapping.untitled().shownBlankBoard)
    let (pick0, lookedUp0) = fixture.pick("two/review.tack", from: overlappingBlankBoard, &overlapping)
    let (window0, watch0) = try #require(overlapping.resolved(pick0, lookedUp0, active: true).openedBoard)
    var shown0 = ShownBoard(window0, watch0)
    shown0.watch = try #require(try fixture.open("two/review.tack", &overlapping, active: true).watchedAgain(window0, key: false))
    #expect(shown0.show(readingB, by: watch0, &overlapping) == [])
    #expect(shown0.show(readingB, &overlapping) == [.close(overlappingBlankBoard), .noteRecent(URL(filePath: b))])
    #expect(overlapping.windows == [window0])

    // A, then B, picked from one blank board, each opening a window: A showing first leaves the blank board
    // to B, the newer request, which closes it as it shows.
    var both = WindowRouting(bench: false)
    let bothBlankBoard = try #require(both.untitled().shownBlankBoard)
    let (pick1, lookedUp1) = fixture.pick("one/review.tack", from: bothBlankBoard, &both)
    let (windowA, watchA) = try #require(both.resolved(pick1, lookedUp1, active: true).openedBoard)
    let (pick2, lookedUp2) = fixture.pick("two/review.tack", from: bothBlankBoard, &both)
    let (windowB2, watchB2) = try #require(both.resolved(pick2, lookedUp2, active: true).openedBoard)
    var shownA = ShownBoard(windowA, watchA)
    var shownB2 = ShownBoard(windowB2, watchB2)
    let readingA = try readings(of: a)[0]
    #expect(shownA.show(readingA, &both) == [.noteRecent(URL(filePath: a))])
    #expect(shownB2.show(readingB, &both) == [.close(bothBlankBoard), .noteRecent(URL(filePath: b))])

    // A's folder replaced at its path, then A asked for again: the reading of the watcher before
    // changes nothing, the new folder's reading answers the request.
    let externalA = try #require(try fixture.open("one/review.tack", &both, active: true).watchedAgain(windowA, key: false))
    shownA.watch = externalA
    #expect(!both.isCurrent(watchA, in: windowA))
    #expect(shownA.show(readingA, by: watchA, &both) == [])
    try #require(rename(a, fixture.folder.path("one/old.tack")) == 0)
    #expect(try tack("new", "one/review.tack", in: fixture.folder).status == 0)
    let replacement = try readings(of: a)[0]
    #expect(shownA.show(replacement, &both) == [.noteRecent(URL(filePath: a))])
    #expect(shownA.show(readingA, by: watchA, &both) == [])
    // The same folder through the data volume's path: realpath keeps that spelling, so only the
    // folder tells it is A's.
    let throughData = "/System/Volumes/Data" + a
    var dataInfo = stat()
    var aInfo = stat()
    try #require(stat(throughData, &dataInfo) == 0 && stat(a, &aInfo) == 0)
    try #require(dataInfo.st_ino == aInfo.st_ino && dataInfo.st_dev == aInfo.st_dev)
    let viaData = try #require(both.request(URL(filePath: throughData)).onlyResolve)
    let lookedUpData = Resolution(URL(filePath: throughData), drafts: fixture.drafts)
    #expect(lookedUpData.intent == .open(ResolvedBoard(path: throughData, origin: .urlEvent)))
    let watchData = try #require(both.resolved(viaData, lookedUpData, active: true).watchedAgain(windowA, key: false))
    shownA.watch = watchData
    #expect(both.boardPaths == [a, b])
    // The folder A's window showed before, now at one/old.tack, is another board.
    let opened = try fixture.open("one/old.tack", &both, active: true)
    let (windowOld, _) = try #require(opened.openedBoard)
    #expect(both.closed(windowOld) == [])
    #expect(both.closed(windowOld) == [])
    #expect(both.boardPaths == [a, b])

    // The folder A's window shows moved, asked for at its place now before that window's watcher said so: A's window
    // would read the path the folder left.
    let moved = fixture.folder.path("one/moved.tack")
    try #require(rename(a, moved) == 0)
    let (windowMoved, watchMoved) = try #require(try fixture.open("one/moved.tack", &both, active: true).openedBoard)
    #expect(windowMoved != windowA)
    #expect(both.boardPaths == [moved, a, b])
    #expect(both.isCurrent(watchMoved, in: windowMoved))
    #expect(both.closed(windowMoved) == [])
    try #require(rename(moved, a) == 0)

    // A link in a folder that may not be searched: the lookup cannot resolve it, and its window
    // cannot read it. Once the folder may be searched again, A opened by its real path and the
    // link asked for again, the link leads to A's window and its own window closes.
    try FileManager.default.createDirectory(atPath: fixture.folder.path("locked"), withIntermediateDirectories: false)
    try #require(symlink(a, fixture.folder.path("locked/alias")) == 0)
    try #require(chmod(fixture.folder.path("locked"), 0) == 0)
    var denied = WindowRouting(bench: false)
    let failed = try fixture.open("locked/alias", &denied, active: true)
    let (windowAlias, watchAlias) = try #require(failed.openedBoard)
    #expect(failed == [.openBoard(windowAlias, path: fixture.folder.path("locked/alias"), watch: watchAlias, screenOf: nil, key: false)])
    var shownAlias = ShownBoard(windowAlias, watchAlias)
    let deniedReading = try readings(of: fixture.folder.path("locked/alias"))[0]
    guard case .failure(let deniedError) = deniedReading else { Issue.record("\(deniedReading) read a board through a folder that may not be searched"); return }
    #expect(deniedError == .io(operation: "open", path: fixture.folder.path("locked/alias"), errno: EACCES))
    #expect(shownAlias.show(deniedReading, &denied) == [])
    try #require(chmod(fixture.folder.path("locked"), 0o755) == 0)
    let (windowReal, watchReal) = try #require(try fixture.open("one/review.tack", &denied, active: true).openedBoard)
    var shownReal = ShownBoard(windowReal, watchReal)
    #expect(shownReal.show(replacement, &denied) == [.noteRecent(URL(filePath: a))])
    let retried = try fixture.open("locked/alias", &denied, active: true)
    let watchRetried = try #require(retried.count == 3 ? Array(retried.prefix(2)).watchedAgain(windowReal, key: false) : nil, "\(retried)")
    #expect(retried[2] == .close(windowAlias))
    shownReal.watch = watchRetried
    #expect(shownReal.show(replacement, &denied) == [.noteRecent(URL(filePath: a))])
    #expect(denied.closed(windowAlias) == [])
    #expect(denied.windows == [windowReal])
    #expect(denied.boardPaths == [a])
}

@Test("T3: each request answered by a saved board's window showing it adds that board to recents once, whatever the request came from, at its path with links resolved, an empty board and one missing an image included; an older revision, a failed reading, a reading of a watcher replaced since and a refresh no request asked for add nothing; a request that waited through failed readings is answered by the first good one; bench mode adds none")
func recentBoards() throws {
    let fixture = try RegistryFixture()
    let a = fixture.folder.path("one/review.tack")
    let boardFile = fixture.folder.path("one/review.tack/board.json")
    let recentA = [WindowEffect.noteRecent(URL(filePath: a))]
    let empty = try readings(of: a)[0]
    try writeImage(fixture.folder.path("p.png"), width: 3, height: 2, shade: 4)
    #expect(try tack("add", "one/review.tack", "p.png", in: fixture.folder).status == 0)
    let revision1 = try readings(of: a)[0]
    let good = try fileBytes(boardFile)
    try Data("not json".utf8).write(to: URL(filePath: boardFile))
    let broken = try readings(of: a, count: 1)[0] 
    let brokenAgain = try readings(of: a, count: 1)[0]
    try good.write(to: URL(filePath: boardFile))
    guard case .failure(let brokenError) = broken else { Issue.record("\(broken) read a board.json that is not JSON"); return }
    #expect(brokenError.code == "malformed-board")

    // A URL event, as from tack open or Finder; the blank board's picker, as Open Board..., Open Recent
    // and Locate... pick; and a lone board dropped on a saved board's window. An empty board counts.
    var origins: [OpenOrigin] = []
    for origin in [OpenOrigin.urlEvent, .blankBoard, .boardWindow] {
        var routing = WindowRouting(bench: false)
        let blankBoard = try #require(routing.untitled().shownBlankBoard)
        let opened: [WindowEffect]
        switch origin {
        case .urlEvent:
            opened = try fixture.open("pick", &routing, active: true)
        case .blankBoard:
            let (pick, lookedUp) = fixture.pick("pick", from: blankBoard, &routing)
            opened = routing.resolved(pick, lookedUp, active: true)
        case .boardWindow:
            let windowB = try #require(try fixture.open("two/review.tack", &routing, active: true).openedBoard).0
            let drop = routing.offer(from: windowB)
            opened = routing.resolved(drop, Resolution([.url(fixture.url("pick"))], on: .savedBoard, drafts: fixture.drafts), active: true)
        }
        let (id, watch) = try #require(opened.openedBoard, "\(origin)")
        var shown = ShownBoard(id, watch)
        let effects = shown.show(empty, &routing)
        #expect(effects == [.close(blankBoard)] + recentA, "\(origin)")
        origins.append(origin)
    }
    #expect(origins == [.urlEvent, .blankBoard, .boardWindow])

    var routing = WindowRouting(bench: false)
    let (id, watch) = try #require(try fixture.open("one/review.tack", &routing, active: false).openedBoard)
    var shown = ShownBoard(id, watch)
    #expect(shown.show(revision1, &routing) == recentA)
    // Asked again through the link at the same revision: once for the request, then nothing.
    shown.watch = try #require(try fixture.open("pick", &routing, active: false).watchedAgain(id, key: false))
    let replaced = watch
    #expect(shown.show(revision1, &routing) == recentA)
    #expect(shown.show(revision1, &routing) == [])
    // Asked again: an older revision, two failed readings and a reading of the watcher before add
    // nothing; the good reading at the revision shown, clearing the problem, answers the request.
    shown.watch = try #require(try fixture.open("one/review.tack", &routing, active: false).watchedAgain(id, key: false))
    #expect(shown.show(empty, &routing) == [])
    #expect(shown.status.problem == .olderRevision(file: boardFile, shown: Revision(1), found: Revision(0)))
    #expect(shown.show(broken, &routing) == [])
    #expect(shown.show(brokenAgain, &routing) == [])
    #expect(shown.show(revision1, by: replaced, &routing) == [])
    #expect(shown.show(revision1, &routing) == recentA)
    #expect(shown.status.problem == nil)
    // tack add with no request: the refresh adds nothing.
    try writeImage(fixture.folder.path("q.png"), width: 2, height: 2, shade: 5)
    #expect(try tack("add", "one/review.tack", "q.png", in: fixture.folder).status == 0)
    let revision2 = try readings(of: a)[0]
    #expect(shown.show(revision2, &routing) == [])

    // Asked again while board.json holds another board at the revision shown: the window keeps the
    // board it shows, so the request waits; the board shown, read again, answers it.
    let b = fixture.folder.path("two/review.tack")
    #expect(try tack("add", "two/review.tack", "p.png", in: fixture.folder).status == 0)
    #expect(try tack("add", "two/review.tack", "q.png", in: fixture.folder).status == 0)
    let revision2Bytes = try fileBytes(boardFile)
    try fileBytes("\(b)/board.json").write(to: URL(filePath: boardFile))
    let divergent = try readings(of: a)[0]
    try revision2Bytes.write(to: URL(filePath: boardFile))
    guard case .success(let divergentBoard) = divergent, case .success(let shownBoard) = revision2 else { Issue.record("\(divergent), \(revision2)"); return }
    try #require(divergentBoard.board.revision == shownBoard.board.revision && divergentBoard.board != shownBoard.board)
    shown.watch = try #require(try fixture.open("pick", &routing, active: false).watchedAgain(id, key: false))
    #expect(shown.show(divergent, &routing) == [])
    #expect(shown.show(revision2, &routing) == recentA)

    // A first reading that fails, then the board repaired: nothing until it shows.
    var repaired = WindowRouting(bench: false)
    let (repairedID, repairedWatch) = try #require(try fixture.open("one/review.tack", &repaired, active: false).openedBoard)
    var repairedShown = ShownBoard(repairedID, repairedWatch)
    #expect(repairedShown.show(broken, &repaired) == [])
    #expect(repairedShown.show(revision2, &repaired) == recentA)

    // A board whose image file is gone still shows, its panel failing in the window: it counts.
    let images = fixture.folder.path("one/review.tack/images")
    let stored = try listing(images)
    try #require(stored.count == 2)
    let held = fixture.folder.path("held-\(stored[0])")
    try #require(rename("\(images)/\(stored[0])", held) == 0)
    var missing = WindowRouting(bench: false)
    let (missingID, missingWatch) = try #require(try fixture.open("one/review.tack", &missing, active: false).openedBoard)
    var missingShown = ShownBoard(missingID, missingWatch)
    #expect(missingShown.show(try readings(of: a)[0], &missing) == recentA)
    try #require(rename(held, "\(images)/\(stored[0])") == 0)

    // Bench mode adds no board to recents.
    var bench = WindowRouting(bench: true)
    let (benchID, benchWatch) = try #require(try fixture.open("one/review.tack", &bench, active: false).openedBoard)
    var benchShown = ShownBoard(benchID, benchWatch)
    #expect(benchShown.show(revision2, &bench) == [])
}

@Test("A refusal's words say what was refused, by its name, and why, as the empty-window design words each one")
func refusalWords() throws {
    let fixture = try RegistryFixture()
    try writeImage(fixture.folder.path("p.png"), width: 3, height: 2, shade: 4)
    try FileManager.default.createDirectory(atPath: fixture.folder.path("Folder"), withIntermediateDirectories: false)
    try #require(symlink(fixture.folder.path("nowhere.png"), fixture.folder.path("gone.png")) == 0)
    let cases: [([OfferedItem], DropTarget, String)] = [
        ([.url(fixture.url("one/review.tack")), .url(fixture.url("two/review.tack"))], .blankBoard, "Drop one board by itself, or drop images together."),
        ([.notAFile], .blankBoard, "Drop files from Finder. Save the image to disk first."),
        ([.url(URL(string: "https://example.com/p.png")!)], .blankBoard, "Drop files from Finder. Save the image to disk first."),
        ([.url(fixture.url("Folder"))], .blankBoard, "Folder ‘Folder’ can’t be added. Drop image files or one Tack board."),
        ([.url(fixture.url("gone.png"))], .blankBoard, "Can’t read ‘gone.png’. No such file or directory."),
        ([.url(fixture.url("X.tack"))], .blankBoard, "Can’t open ‘X.tack’. \(fixture.folder.path("X.tack/board.json")) at .rounds[0].columns: expected a whole number of at least 1, found 0."),
    ]
    for (offer, target, words) in cases {
        guard case .refused(let refusal) = Resolution(offer, on: target, drafts: fixture.drafts).intent else {
            Issue.record("\(offer) on \(target) was not refused")
            continue
        }
        #expect(refusal.message == words, "\(offer)")
    }
    #expect(DropRefusal.noSheetShown.message == "This window shows no sheet yet. Try again once it does.")
    #expect(DraftRequest.busyMessage == "This temporary board is open in another copy of Tack.")
}

@Test("T5: Save, Save As and zoom follow the key window alone: none for the blank board, a problem window or no key window, Save As and zoom for a saved board, whichever other windows are open")
func menuEligibility() throws {
    let fixture = try RegistryFixture()
    var routing = WindowRouting(bench: false)
    let blankBoard = try #require(routing.untitled().shownBlankBoard)
    let (board, _) = try #require(try fixture.open("one/review.tack", &routing, active: false).openedBoard)
    let web = URL(string: "https://example.com/board.tack")!
    let asked = try #require(routing.request(web).onlyResolve)
    let problem = try #require(routing.resolved(asked, Resolution(web, drafts: fixture.drafts), active: false).problemWindow)
    let none = MenuEligibility(save: false, saveAs: false, zoom: false)
    #expect(routing.menu(key: blankBoard) == none)
    #expect(routing.menu(key: board) == MenuEligibility(save: false, saveAs: true, zoom: true))
    #expect(routing.menu(key: problem) == none)
    #expect(routing.menu(key: nil) == none)
    #expect(routing.closed(board) == [])
    #expect(routing.menu(key: board) == none)
}

@Test("The recent boards list each board once, newest first, by its name, with its folder's name beside a name another entry shares, and its path as help, and leave out what is not a board; an empty list says so")
func recentBoardsList() {
    let urls = ["/u/one/review.tack", "/u/X.tack", "/u/two/review.tack", "/u/one/review.tack", "/v/one/review.tack"].map { URL(filePath: $0) }
    #expect(RecentBoards.list(urls) == [
        RecentBoard(url: urls[0], title: "review.tack — one", help: "/u/one/review.tack"),
        RecentBoard(url: urls[1], title: "X.tack", help: "/u/X.tack"),
        RecentBoard(url: urls[2], title: "review.tack — two", help: "/u/two/review.tack"),
        RecentBoard(url: urls[4], title: "review.tack — one", help: "/v/one/review.tack"),
    ])
    #expect(RecentBoards.list([]) == [])
    #expect(RecentBoards.list([URL(filePath: "/u/a.png"), URL(filePath: "/u/notes")]) == [])
    #expect(RecentBoards.emptyTitle == "No recent boards")
}

@Test("T2: a board picked in Tack, from Open Board… or the recent boards, opens from the window it was picked in, at the blank board's frame from there, or from no window; a recent board no longer there asks to locate it, leaving the blank board, and the board located replaces it; one that cannot be read says why where it was picked; a pick from a window closed since comes from no window")
func pickedBoards() throws {
    let fixture = try RegistryFixture()
    let a = fixture.folder.path("one/review.tack")
    let b = fixture.folder.path("two/review.tack")
    let moved = fixture.folder.path("two/moved.tack")
    let gone = fixture.folder.path("gone/review.tack")
    let malformed = "Can’t open ‘X.tack’. \(fixture.folder.path("X.tack/board.json")) at .rounds[0].columns: expected a whole number of at least 1, found 0."
    var routing = WindowRouting(bench: false)
    let blankBoard = try #require(routing.untitled().shownBlankBoard)

    // A recent board moved away, or whose folder is gone: Locate… is offered where it was picked,
    // and the blank board stays; Retry finds it missing still.
    try #require(rename(b, moved) == 0)
    let stale: [WindowEffect] = [.locate(URL(filePath: b), message: "Can’t find ‘review.tack’ at \(b).", from: blankBoard)]
    #expect(fixture.choose(routing.pickRecent(URL(filePath: b), from: blankBoard), &routing, active: true) == stale)
    #expect(fixture.choose(routing.pickRecent(URL(filePath: b), from: blankBoard), &routing, active: true) == stale)
    #expect(fixture.choose(routing.pickRecent(URL(filePath: gone), from: blankBoard), &routing, active: true)
        == [.locate(URL(filePath: gone), message: "Can’t find ‘review.tack’ at \(gone).", from: blankBoard)])
    #expect(routing.windows == [blankBoard])

    // The board located opens at the blank board's frame, key while Tack is active, and the blank board closes
    // as it shows.
    let located = fixture.choose(routing.pick([.url(URL(filePath: moved))], from: blankBoard), &routing, active: true)
    let (window, watch) = try #require(located.openedBoard)
    #expect(located == [.openBoard(window, path: moved, watch: watch, screenOf: blankBoard, key: true)])
    var shown = ShownBoard(window, watch)
    #expect(shown.show(try readings(of: moved)[0], &routing) == [.close(blankBoard), .noteRecent(URL(filePath: moved))])

    // A recent board that cannot be read says why on the window it was picked from.
    let corrupt = fixture.choose(routing.pickRecent(fixture.url("X.tack"), from: window), &routing, active: true)
    guard corrupt.count == 1, case .refuse(let refusal, on: window) = corrupt[0] else {
        Issue.record("\(corrupt)")
        return
    }
    #expect(refusal.message == malformed)

    // From the File menu with no window open: the board opens key and at no frame, and what cannot be
    // opened says so in a window of its own.
    var empty = WindowRouting(bench: false)
    let fromMenu = fixture.choose(empty.pick([.url(URL(filePath: a))], from: nil), &empty, active: true)
    let (first, firstWatch) = try #require(fromMenu.openedBoard)
    #expect(fromMenu == [.openBoard(first, path: a, watch: firstWatch, screenOf: nil, key: true)])
    let refused = fixture.choose(empty.pickRecent(fixture.url("X.tack"), from: nil), &empty, active: true)
    let problem = try #require(refused.problemWindow)
    #expect(refused == [.showProblem(problem, malformed)])
    #expect(fixture.choose(empty.pickRecent(URL(filePath: b), from: nil), &empty, active: true)
        == [.locate(URL(filePath: b), message: "Can’t find ‘review.tack’ at \(b).", from: nil)])

    // A pick from a window that closed since comes from no window.
    #expect(empty.closed(first) == [])
    let late = fixture.choose(empty.pick([.url(URL(filePath: a))], from: first), &empty, active: false)
    let (again, againWatch) = try #require(late.openedBoard)
    #expect(late == [.openBoard(again, path: a, watch: againWatch, screenOf: nil, key: false)])
}

extension Array where Element == DraftEffect {
    /// The opening of effects that are one board to make or reopen and nothing else, or nil.
    fileprivate var onlyOpening: DraftOpening? {
        guard count == 1, case .open(let opening) = self[0] else { return nil }
        return opening
    }
}

/// Three images, a saved board named A.tack and the store temporary boards are made in, in one folder.
struct HeldDraftsFixture {
    let folder: TemporaryFolder
    let store: DraftStore

    init() throws {
        folder = try TemporaryFolder()
        for (shade, name) in ["a.png", "b.png", "c.png"].enumerated() {
            try writeImage(folder.path(name), width: 3, height: 2, shade: shade + 1)
        }
        #expect(try tack("new", "A.tack", in: folder).status == 0)
        store = DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
    }

    func url(_ name: String) -> URL { folder.url.appending(path: name) }

    func request(_ name: String) -> ImportRequest { ImportRequest(source: url(name), label: nil) }

    /// Makes a temporary board of the image `name` and lets its lease go, as a crash leaves one.
    func leave(_ name: String) throws -> DraftID { try store.createDraft([request(name)]).draft.id }

    /// Puts another board in the place of the temporary board `id`, and gives where the one it was is now.
    @discardableResult
    func replaceBoard(of id: DraftID) throws -> URL {
        let aside = url("aside-\(id).tack")
        try #require(rename(boardURL(id).filePath, aside.filePath) == 0)
        _ = try BoardFolder.create(at: boardURL(id))
        return aside
    }

    func draftFolder(_ id: DraftID) -> URL { store.root.appending(path: id.rawValue, directoryHint: .isDirectory) }

    func boardURL(_ id: DraftID) -> URL { draftFolder(id).appending(path: DraftStore.boardName, directoryHint: .isDirectory) }

    func board(_ id: DraftID) throws -> Board { try BoardFolder.open(at: boardURL(id)).read() }

    func drop(_ names: String...) -> Drop { Drop(names.map(request), on: .initial) }

    /// Makes a temporary board of the image `name` and has `routing` hold it, as the app does.
    func hold(_ name: String, _ routing: inout DraftRouting) throws -> DraftID {
        let started = routing.start([request(name)])
        let effects = routing.opened(try #require(started.onlyOpening).perform())
        try #require(effects.count == 1)
        guard case .opened(let id, _) = effects[0] else { preconditionFailure("\(effects) opens no board") }
        return id
    }

    /// The round `drop` added to the temporary board `id`, with the board as it is now, as an add gives
    /// it with every thumbnail written; its panels hold the drop's images, in order, byte for byte.
    func added(_ drop: Drop, to id: DraftID) throws -> AddedRound {
        let board = try board(id)
        let matching = board.rounds.filter { $0.id == drop.round }
        try #require(matching.count == 1)
        let images = try matching[0].panels.map { try fileBytes("\(boardURL(id).filePath)/\($0.image.path)") }
        #expect(try images == drop.images.map { try fileBytes($0.source.filePath) })
        return AddedRound(board: board, round: matching[0], thumbnailWarnings: [])
    }

    /// The bytes of the record and of board.json of the temporary board `id`.
    func files(_ id: DraftID) throws -> [Data] {
        try [fileBytes(draftFolder(id).appending(path: "draft.json").filePath), fileBytes(boardURL(id).appending(path: "board.json").filePath)]
    }
}

@Test("T3: a temporary board whose record names no round on it is never held: a scan finds it with no drop recorded, a URL event and an offer refuse it, and reopening it by its id refuses it too, its record and board as they were and its lease let go; recovery offers to reveal it, leave it for later or move it to the Trash, and to reopen only a board whose record names a drop, which is then held, once; a draft folder with no record is not reopened either")
func unrecordedBoardNeverRegisters() throws {
    let fixture = try HeldDraftsFixture()
    let unrecorded = try {
        let reserved = try fixture.store.reserveDraft()
        _ = try reserved.createBoard()
        return reserved.id
    }()
    let board = fixture.boardURL(unrecorded)
    #expect(try tack("add", board.filePath, "b.png", in: fixture.folder).status == 0)
    let recorded = try fixture.store.createDraft([fixture.request("a.png")]).draft.id
    let round = try #require(try fixture.board(recorded).rounds.first).id

    let found = Dictionary(uniqueKeysWithValues: try fixture.store.recoverableDrafts().map { ($0.name, $0.state) })
    #expect(found == [
        unrecorded.rawValue: .recoverable(revision: Revision(1), lastDrop: nil),
        recorded.rawValue: .recoverable(revision: Revision(1), lastDrop: .committed(round)),
    ])
    #expect(RecoveryChoice.offered(lastDrop: nil) == [.reveal, .later, .moveToTrash])
    #expect(RecoveryChoice.offered(lastDrop: .committed(round)) == [.reopen, .reveal, .later, .moveToTrash])

    var routing = DraftRouting(store: fixture.store)
    let refusal = DropRefusal.unrecordedTemporaryBoard(path: board.filePath)
    #expect(BoardIntake.resolve(board, origin: .urlEvent, drafts: routing.drafts) == .refused(refusal))
    #expect(BoardIntake.classify([.url(board)], on: .blankBoard, drafts: routing.drafts) == .refused(refusal))

    let before = try fixture.files(unrecorded)
    let direct = try #require(routing.reopen(unrecorded).onlyOpening)
    #expect(routing.opened(direct.perform()) == [.refused(.notReopened(refusal))])
    #expect(routing.drafts.held == [])
    #expect(try fixture.files(unrecorded) == before)
    #expect(try listing(fixture.draftFolder(unrecorded).filePath) == ["Untitled.tack", "draft.json"])
    _ = try fixture.store.openDraft(unrecorded)

    // A board whose record names its drop is held, once: asked for again, its window shows.
    let reopening = try #require(routing.reopen(recorded).onlyOpening)
    let reopened = reopening.perform()
    #expect(routing.opened(reopened) == [.opened(recorded, first: nil)])
    #expect(routing.drafts.held == [recorded])
    #expect(routing.opened(reopened) == [])
    #expect(routing.reopen(recorded) == [.show(recorded)])
    #expect(routing.drafts.held == [recorded])

    // A folder a crash left before its first record opens in the store for the Trash only.
    let recordless = try fixture.store.makeDraftFolder()
    let trashOnly = try #require(routing.reopen(recordless).onlyOpening)
    #expect(routing.opened(trashOnly.perform()) == [
        .refused(.notReopened(.temporaryBoard(.notADraft(folder: fixture.draftFolder(recordless).filePath, .recordMissing)))),
    ])
    #expect(routing.drafts.held == [recorded])
}

extension WorkStart {
    /// The operation that started, or nil when the work was refused.
    fileprivate var operation: DraftOperation? {
        guard case .run(let operation) = self else { return nil }
        return operation
    }
}

/// For work that is not Trash: the Trash is never asked for.
func noTrash(_ folder: URL) throws(TrashRefusal) {
    Issue.record("\(folder.filePath) was to go to the Trash")
}

/// A folder in place of the Trash: a move to it renames a folder into it, and each folder moved is
/// counted. A rename that fails is refused in the system's words for its error. The Finder is never
/// asked.
private final class TrashBin {
    let folder: TemporaryFolder
    private(set) var moved: [String] = []

    init() throws {
        folder = try TemporaryFolder()
    }

    func move(_ url: URL) throws(TrashRefusal) {
        guard rename(url.filePath, folder.path(url.lastPathComponent)) == 0 else {
            throw TrashRefusal(reason: String(cString: strerror(errno)))
        }
        moved.append(url.filePath)
    }
}

@Test("T3: a temporary board this process moved to the Trash or saved is never held again: asked for by its id once its folder is back, it is refused before any work, and so is a request let start before, whose outcome comes after; another board is made and held once, though its outcome is given again and its opening performed again; of two requests for one board, one that finds the other's lease says nothing, and one refused by another holder is refused once")
func retiredIDNeverReachesRegister() throws {
    let fixture = try HeldDraftsFixture()
    let bin = try TrashBin()
    var routing = DraftRouting(store: fixture.store)

    // Left by a crash, D is asked for twice; the first request's outcome holds it.
    let d = try fixture.store.createDraft([fixture.request("a.png")]).draft.id
    let delayedD = try {
        let first = try #require(routing.reopen(d).onlyOpening)
        let delayed = try #require(routing.reopen(d).onlyOpening)
        #expect(routing.opened(first.perform()) == [.opened(d, first: nil)])
        return delayed
    }()
    let before = try fixture.files(d)
    do {
        let trash = try #require(routing.begin(.trash, on: d).operation)
        #expect(routing.complete(trash.perform(movingToTrash: bin.move)) == [.trashed(d)])
    }
    #expect(bin.moved == [fixture.store.root.appending(path: d.rawValue, directoryHint: .isDirectory).filePath])
    #expect(routing.drafts.held == [])
    #expect(routing.retired == [d: .trashed])

    // Put back whole, D is a board intake would reopen: this process refuses it.
    try #require(rename(bin.folder.path(d.rawValue), fixture.draftFolder(d).filePath) == 0)
    #expect(BoardIntake.resolve(fixture.boardURL(d), origin: .urlEvent, drafts: routing.drafts) == .reopen(d))
    #expect(routing.reopen(d) == [.refused(.retired(d, .trashed))])
    #expect(routing.opened(delayedD.perform()) == [.refused(.retired(d, .trashed))])
    #expect(routing.begin(.save(to: fixture.url("Late.tack")), on: d) == .retired(.trashed))
    #expect(routing.drafts.held == [])
    #expect(routing.retired == [d: .trashed])
    #expect(try fixture.files(d) == before)
    #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("Late.tack")))

    // The same for a board saved since.
    let e = try fixture.store.createDraft([fixture.request("b.png")]).draft.id
    let s = fixture.url("S.tack")
    let delayedE = try {
        let first = try #require(routing.reopen(e).onlyOpening)
        let delayed = try #require(routing.reopen(e).onlyOpening)
        #expect(routing.opened(first.perform()) == [.opened(e, first: nil)])
        return delayed
    }()
    do {
        let save = try #require(routing.begin(.save(to: s), on: e).operation)
        let saved = routing.complete(save.perform(movingToTrash: noTrash))
        #expect(saved == [.saved(e, DraftSaved(board: s, folderLeft: nil))])
    }
    #expect(routing.reopen(e) == [.refused(.retired(e, .saved(board: s)))])
    #expect(routing.opened(delayedE.perform()) == [.refused(.retired(e, .saved(board: s)))])
    #expect(routing.drafts.held == [])
    #expect(routing.retired == [d: .trashed, e: .saved(board: s)])

    // A board made now is a board of its own, held once.
    let making = try #require(routing.start([fixture.request("c.png")]).onlyOpening)
    let made = making.perform()
    let effects = routing.opened(made)
    let f = try #require(routing.drafts.held.first)
    let board = try fixture.board(f)
    #expect(board.revision == Revision(1))
    #expect(effects == [.opened(f, first: AddedRound(board: board, round: try #require(board.rounds.first), thumbnailWarnings: []))])
    #expect(routing.opened(made) == [])
    #expect(routing.opened(making.perform()) == [])
    #expect(routing.drafts.held == [f])
    #expect(try listing(fixture.store.root.filePath) == [d.rawValue, f.rawValue].sorted())

    // Asked for twice before either outcome is given, G is held under the first request's lease: the
    // second finds that lease taken, and given first it says nothing, as no other copy of Tack has G.
    let g = try fixture.store.createDraft([fixture.request("a.png")]).draft.id
    let winning = try #require(routing.reopen(g).onlyOpening)
    let losing = try #require(routing.reopen(g).onlyOpening)
    let won = winning.perform()
    #expect(routing.opened(losing.perform()) == [])
    #expect(routing.drafts.held == [f])
    #expect(routing.opened(won) == [.opened(g, first: nil)])
    #expect(routing.drafts.held == [f, g])

    // Another holder's lease refuses both requests: that is said once, by the outcome given last.
    let h = try fixture.store.createDraft([fixture.request("b.png")]).draft.id
    let elsewhere = try fixture.store.openDraft(h)
    let one = try #require(routing.reopen(h).onlyOpening)
    let two = try #require(routing.reopen(h).onlyOpening)
    withExtendedLifetime(elsewhere) {
        #expect(routing.opened(two.perform()) == [])
        #expect(routing.opened(one.perform()) == [.refused(.busy(h))])
    }
    #expect(routing.drafts.held == [f, g])
}

extension Array where Element == SessionEffect {
    /// The operation of effects that are one write starting and nothing else, or nil.
    fileprivate var onlyRun: DraftOperation? {
        guard count == 1, case .run(let operation) = self[0] else { return nil }
        return operation
    }

    /// The question these effects end on, when they are `leading` and then one question about
    /// `draft`, or nil.
    fileprivate func question(about draft: DraftID, after leading: [SessionEffect] = []) -> CloseQuestion? {
        guard count == leading.count + 1, Array(prefix(leading.count)) == leading,
              case .prompt(let question) = last, question.draft == draft
        else { return nil }
        return question
    }

    /// The receipt of the save of `draft` among these effects, or nil.
    fileprivate func saveReceipt(of draft: DraftID) -> DraftSaved? {
        for case .saved(draft, let saved) in self { return saved }
        return nil
    }

    /// The receipt of the copy of `draft` among these effects, or nil.
    fileprivate func copyReceipt(of draft: DraftID) -> BoardCopied? {
        for case .copied(draft, let copied) in self { return copied }
        return nil
    }
}

extension QuitStart {
    /// The effects of a quit that waits, or nil when nothing is left to wait for.
    fileprivate var waiting: [SessionEffect]? {
        guard case .later(let effects) = self else { return nil }
        return effects
    }
}

@Test("T5: one write runs on a temporary board at a time, and the app is to perform it once, though it is given twice; a completion given again, or from the operation performed again, in either order, changes nothing, and each drop is one round; an add begun before its board's window was shown again commits all the same, and the window's watcher is the one it was shown again with; nothing starts while the board is asked about or once it is saved")
func oneWriteSurvivesLateDelivery() throws {
    let fixture = try HeldDraftsFixture()
    var routing = DraftRouting(store: fixture.store)
    let d = try fixture.hold("a.png", &routing)
    let s = fixture.url("S.tack")

    let firstDrop = fixture.drop("b.png")
    let first = try #require(routing.begin(.add(firstDrop), on: d).operation)
    #expect(routing.begin(.save(to: s), on: d) == .busy(.adding))
    #expect(routing.dispatch(first) == true)
    #expect(routing.dispatch(first) == false)
    let firstDone = first.perform(movingToTrash: noTrash)
    let firstAdded = try fixture.added(firstDrop, to: d)
    #expect(firstAdded.board.revision == Revision(2))
    #expect(routing.complete(firstDone) == [.added(d, firstAdded)])

    // The first add's completion, given again while a second add runs, changes nothing.
    let secondDrop = fixture.drop("c.png")
    let second = try #require(routing.begin(.add(secondDrop), on: d).operation)
    #expect(routing.complete(firstDone) == [])
    #expect(routing.begin(.trash, on: d) == .busy(.adding))
    #expect(routing.dispatch(first) == false)
    #expect(routing.dispatch(second) == true)
    let secondDone = second.perform(movingToTrash: noTrash)
    let secondAdded = try fixture.added(secondDrop, to: d)
    #expect(secondAdded.board.revision == Revision(3))
    #expect(routing.complete(secondDone) == [.added(d, secondAdded)])

    // Asked for again while a third add runs, D's window shows under a watcher of its own, which
    // stays the window's: the add begun under the one before commits all the same.
    let watchBefore = routing.watch(of: d)
    #expect(watchBefore != nil)
    let thirdDrop = fixture.drop("b.png", "c.png")
    let third = try #require(routing.begin(.add(thirdDrop), on: d).operation)
    #expect(routing.dispatch(third) == true)
    #expect(routing.reopen(d) == [.show(d)])
    let watchNow = routing.watch(of: d)
    #expect(watchNow != nil && watchNow != watchBefore)
    let thirdDone = third.perform(movingToTrash: noTrash)
    let thirdAdded = try fixture.added(thirdDrop, to: d)
    #expect(thirdAdded.board.revision == Revision(4))
    #expect(routing.complete(thirdDone) == [.added(d, thirdAdded)])
    #expect(routing.watch(of: d) == watchNow)

    // Asked about, then saved, the board takes no write.
    let question = try #require(routing.close(d).question(about: d))
    #expect(routing.begin(.add(fixture.drop("a.png")), on: d) == .deciding)
    let save = try #require(routing.answer(.save(to: s), to: question).onlyRun)
    #expect(routing.dispatch(save) == true)
    let saved = routing.complete(save.perform(movingToTrash: noTrash))
    let receipt = try #require(saved.saveReceipt(of: d))
    #expect(saved == [.saved(d, receipt), .closeWindow(d)])
    #expect(receipt.board == s)
    #expect(routing.begin(.add(fixture.drop("a.png")), on: d) == .retired(.saved(board: s)))
    #expect(routing.dispatch(save) == false)
    #expect(try BoardFolder.open(at: s).read() == thirdAdded.board)

    // An operation performed twice does its work once, whichever completion comes first.
    for repeatFirst in [true, false] {
        let e = try fixture.hold("a.png", &routing)
        let drop = fixture.drop("b.png")
        let add = try #require(routing.begin(.add(drop), on: e).operation)
        let done = add.perform(movingToTrash: noTrash)
        let again = add.perform(movingToTrash: noTrash)
        let added = try fixture.added(drop, to: e)
        #expect(added.board.revision == Revision(2) && added.board.rounds.count == 2)
        if repeatFirst {
            #expect(routing.complete(again) == [])
            #expect(routing.begin(.trash, on: e) == .busy(.adding))
        }
        #expect(routing.complete(done) == [.added(e, added)])
        #expect(routing.complete(again) == [])
        #expect(try fixture.board(e) == added.board)
    }
}

@Test("T5: a round committed with thumbnails it could not write keeps its warnings in the images' order and is not added again; a failed add says why, in the store's error, and only a drop its record says did not commit is offered again, as the same drop, once, beside what tack add added before; one that committed leads to another reading of the board, and one whose outcome is unknown to nothing; the verdict taken as the add failed counts, whatever the files say later; a board at the last revision and an image stored with other bytes, as a link or behind one refuse the add, and a stored image that is gone is stored again")
func warningsAndFailuresKeepTheirDrop() throws {
    let fixture = try HeldDraftsFixture()
    var routing = DraftRouting(store: fixture.store)

    // B, A, B, then C with a file in place of the thumbnails folder: the round commits, with a
    // warning for each image the board shows, first use first.
    let making = routing.start([fixture.request("b.png"), fixture.request("a.png"), fixture.request("b.png")])
    let opened = routing.opened(try #require(making.onlyOpening).perform())
    let d = try #require(routing.drafts.held.first)
    let firstRound = try #require(try fixture.board(d).rounds.first)
    #expect(opened == [.opened(d, first: AddedRound(board: try fixture.board(d), round: firstRound, thumbnailWarnings: []))])
    let thumbnails = fixture.boardURL(d).appending(path: "thumbnails").filePath
    try FileManager.default.moveItem(atPath: thumbnails, toPath: fixture.folder.path("thumbnails-aside"))
    try Data("not a folder".utf8).write(to: URL(filePath: thumbnails))
    let warnedDrop = fixture.drop("c.png")
    let warning = try #require(routing.begin(.add(warnedDrop), on: d).operation)
    let warned = routing.complete(warning.perform(movingToTrash: noTrash))
    let committed = try fixture.added(warnedDrop, to: d)
    #expect(committed.board.revision == Revision(2) && committed.board.rounds.count == 2)
    let shown = firstRound.panels.prefix(2).map(\.image) + committed.round.panels.map(\.image)
    #expect(try shown.map { try fileBytes("\(fixture.boardURL(d).filePath)/\($0.path)") } == ["b.png", "a.png", "c.png"].map { try fileBytes(fixture.folder.path($0)) })
    #expect(warned == [.added(d, AddedRound(board: committed.board, round: committed.round, thumbnailWarnings: shown.map {
        ThumbnailWarning(image: $0, error: .io(operation: "open", path: thumbnails, errno: ENOTDIR))
    }))])
    #expect(routing.retryOffer(for: d) == nil)
    #expect(routing.retry(warnedDrop, on: d) == nil)

    // A drop that is no image did not commit: the same drop is offered, and nothing runs by itself.
    let e = try fixture.hold("a.png", &routing)
    let plain = fixture.folder.path("plain.png")
    try Data("just text\n".utf8).write(to: URL(filePath: plain))
    #expect(try tack("add", fixture.boardURL(e).filePath, "c.png", in: fixture.folder).status == 0)
    let plainDrop = fixture.drop("plain.png")
    let failing = try #require(routing.begin(.add(plainDrop), on: e).operation)
    #expect(routing.complete(failing.perform(movingToTrash: noTrash)) == [.addFailed(e, .tack(.notAnImage(path: plain)), .notCommitted)])
    #expect(try fixture.board(e).revision == Revision(2))
    #expect(routing.retryOffer(for: e) == plainDrop)
    #expect(routing.retry(warnedDrop, on: e) == nil)

    // With the image put right, the drop added again when asked is an operation of its own for the same
    // round, which the board then holds once, beside the round tack add added before.
    try writeImage(plain, width: 5, height: 4, shade: 40)
    let retry = try #require(routing.retry(plainDrop, on: e)?.operation)
    #expect(retry.work == .addAgain(plainDrop) && retry.id != failing.id)
    #expect(routing.retryOffer(for: e) == nil)
    #expect(routing.retry(plainDrop, on: e) == nil)
    #expect(routing.complete(retry.perform(movingToTrash: noTrash)) == [.added(e, try fixture.added(plainDrop, to: e))])
    let both = try fixture.board(e)
    #expect(both.revision == Revision(3) && both.rounds.count == 3)
    #expect(try both.rounds[1].panels.map { try fileBytes("\(fixture.boardURL(e).filePath)/\($0.image.path)") } == [fileBytes(fixture.folder.path("c.png"))])

    // A record that cannot be written still names the drop before: what came of this one is unknown,
    // so it is not offered, also once the record could be written.
    let atThree = try fixture.files(e)
    let unrecordedDrop = fixture.drop("b.png")
    let unrecorded = try #require(routing.begin(.add(unrecordedDrop), on: e).operation)
    try #require(chmod(fixture.draftFolder(e).filePath, 0o555) == 0)
    let unknown = unrecorded.perform(movingToTrash: noTrash)
    try #require(chmod(fixture.draftFolder(e).filePath, 0o755) == 0)
    let unknownEffects = routing.complete(unknown)
    try #require(unknownEffects.count == 1)
    guard case .addFailed(e, .tack(.io(operation: "create", path: _, errno: EACCES)), .recordNamesOther(.committed(plainDrop.round))) = unknownEffects[0] else {
        Issue.record("\(unknownEffects[0]) is not the refused record write, the drop before still named")
        return
    }
    #expect(routing.retryOffer(for: e) == nil)
    #expect(routing.retry(unrecordedDrop, on: e) == nil)
    #expect(try fixture.files(e) == atThree)

    // The verdict was read as the add failed: a record unreadable by the time it is given changes
    // nothing.
    let missing = fixture.folder.path("missing.png")
    let missingDrop = fixture.drop("missing.png")
    let absent = try #require(routing.begin(.add(missingDrop), on: e).operation)
    let absentDone = absent.perform(movingToTrash: noTrash)
    let record = fixture.draftFolder(e).appending(path: "draft.json").filePath
    try #require(chmod(record, 0) == 0)
    #expect(routing.complete(absentDone) == [.addFailed(e, .tack(.imageNotFound(path: missing)), .notCommitted)])
    try #require(chmod(record, 0o600) == 0)
    #expect(routing.retryOffer(for: e) == missingDrop)

    // With board.json put back to a revision before the drop began, the drop added again is refused
    // and what came of it cannot be read: it is not offered again.
    let manifest = fixture.boardURL(e).appending(path: "board.json")
    try BoardFile.encode(Board(revision: Revision(2), rounds: Array(both.rounds.prefix(2)), marks: [])).write(to: manifest)
    let rolledBack = DraftStoreError.notADraft(folder: fixture.draftFolder(e).filePath, .boardRolledBack(revision: Revision(2), base: Revision(3)))
    let again = try #require(routing.retry(missingDrop, on: e)?.operation)
    #expect(routing.complete(again.perform(movingToTrash: noTrash)) == [.addFailed(e, rolledBack, .unreadable(rolledBack))])
    #expect(routing.retryOffer(for: e) == nil)

    // No disk failure here leaves a round committed: its verdict leads to another reading alone.
    #expect(DropCommit.committed.next == .readAgain)
    #expect(DropCommit.notCommitted.next == .offerRetry)
    #expect(DropCommit.mayHaveBeenRemoved.next == .checkBoard)
    #expect(DropCommit.recordNamesOther(nil).next == .nothing)
    #expect(DropCommit.recordNamesOther(.notCommitted(plainDrop.round)).next == .nothing)
    #expect(DropCommit.unreadable(rolledBack).next == .nothing)

    // A drop offered stays offered beside another drop added, and once it is added itself, also as any
    // other drop is, it is offered no more.
    let h = try fixture.hold("a.png", &routing)
    let late = fixture.folder.path("late.png")
    let lateDrop = fixture.drop("late.png")
    let tooEarly = try #require(routing.begin(.add(lateDrop), on: h).operation)
    #expect(routing.complete(tooEarly.perform(movingToTrash: noTrash)) == [.addFailed(h, .tack(.imageNotFound(path: late)), .notCommitted)])
    let otherDrop = fixture.drop("b.png")
    let other = try #require(routing.begin(.add(otherDrop), on: h).operation)
    #expect(routing.complete(other.perform(movingToTrash: noTrash)) == [.added(h, try fixture.added(otherDrop, to: h))])
    #expect(routing.retryOffer(for: h) == lateDrop)
    try writeImage(late, width: 5, height: 4, shade: 41)
    let afresh = try #require(routing.begin(.add(lateDrop), on: h).operation)
    #expect(routing.complete(afresh.perform(movingToTrash: noTrash)) == [.added(h, try fixture.added(lateDrop, to: h))])
    #expect(routing.retryOffer(for: h) == nil)
    #expect(routing.retry(lateDrop, on: h) == nil)

    // A board at the last revision takes no round.
    let f = try fixture.hold("a.png", &routing)
    let atFirst = try fixture.board(f)
    let full = BoardFile.encode(Board(revision: Revision(9_223_372_036_854_775_807), rounds: atFirst.rounds, marks: []))
    let fullFile = fixture.boardURL(f).appending(path: "board.json")
    try full.write(to: fullFile)
    let over = try #require(routing.begin(.add(fixture.drop("b.png")), on: f).operation)
    #expect(routing.complete(over.perform(movingToTrash: noTrash))
        == [.addFailed(f, .tack(.revisionExhausted(board: fixture.boardURL(f).filePath)), .notCommitted)])
    #expect(try fileBytes(fullFile.filePath) == full)

    // The image stored for A, once its bytes are not A's, refuses A again and stays as it is; whole,
    // it is used again, and gone, it is stored again.
    let g = try fixture.hold("a.png", &routing)
    let image = try #require(try fixture.board(g).rounds.first?.panels.first).image
    let stored = "\(fixture.boardURL(g).filePath)/\(image.path)"
    let bytes = try fileBytes(stored)
    func addA() throws -> [SessionEffect] {
        let add = try #require(routing.begin(.add(fixture.drop("a.png")), on: g).operation)
        return routing.complete(add.perform(movingToTrash: noTrash))
    }
    try Data("other bytes".utf8).write(to: URL(filePath: stored))
    #expect(try addA() == [.addFailed(g, .tack(.io(operation: "store", path: stored, errno: EEXIST)), .notCommitted)])
    #expect(try fileBytes(stored) == Data("other bytes".utf8))
    #expect(try fixture.board(g).revision == Revision(1))
    try bytes.write(to: URL(filePath: stored))
    _ = try addA()
    #expect(try fixture.board(g).revision == Revision(2))
    try #require(unlink(stored) == 0)
    _ = try addA()
    #expect(try fixture.board(g).revision == Revision(3))
    #expect(try fileBytes(stored) == bytes)
    #expect(try listing(fixture.boardURL(g).appending(path: "images").filePath) == [URL(filePath: stored).lastPathComponent])

    // A link at its name, to the same bytes, refuses A too; a link in place of the images folder
    // leaves what came of the drop unknown.
    let elsewhere = fixture.folder.path("elsewhere.png")
    try #require(rename(stored, elsewhere) == 0 && symlink(elsewhere, stored) == 0)
    #expect(try addA() == [.addFailed(g, .tack(.io(operation: "store", path: stored, errno: ELOOP)), .notCommitted)])
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: stored) == elsewhere)
    let images = fixture.boardURL(g).appending(path: "images").filePath
    let moved = fixture.folder.path("images-aside")
    try #require(rename(images, moved) == 0 && symlink(moved, images) == 0)
    let noImages = DraftStoreError.tack(.notABoard(path: fixture.boardURL(g).filePath, missing: "images folder"))
    #expect(try addA() == [.addFailed(g, noImages, .unreadable(noImages))])
    #expect(routing.retryOffer(for: g) == nil)
    #expect(try fixture.board(g).revision == Revision(3))
}

@Test("T5: closing a temporary board asks a question, whose sheet shows until its own answer; a copy and a failed save ask again, each a question of its own that no answer to one before touches; Cancel, on the sheet or in the panel it led to, answers the question once, leaves the board open and, when a quit waits, answers it no, once; while the sheet shows, the quit is cancelled on it alone")
func closePanelAnswersExactQuestion() throws {
    let fixture = try HeldDraftsFixture()
    var routing = DraftRouting(store: fixture.store)
    let d = try fixture.hold("a.png", &routing)
    let c = fixture.url("C.tack")

    let first = try #require(routing.close(d).question(about: d))
    #expect(routing.question == first)
    let copy = try #require(routing.answer(.copy(to: c), to: first).onlyRun)
    #expect(routing.question == nil)
    let copied = routing.complete(copy.perform(movingToTrash: noTrash))
    let receipt = try #require(copied.copyReceipt(of: d))
    let second = try #require(copied.question(about: d, after: [.copied(d, receipt)]))
    #expect(second != first)
    #expect(receipt.board == c)
    #expect(try BoardFolder.open(at: c).read() == fixture.board(d))
    for late in [CloseAnswer.save(to: fixture.url("Late.tack")), .trash, .cancel] {
        #expect(routing.answer(late, to: first) == [])
        #expect(routing.question == second)
    }

    let taken = fixture.url("A.tack")
    let save = try #require(routing.answer(.save(to: taken), to: second).onlyRun)
    let third = try #require(routing.complete(save.perform(movingToTrash: noTrash))
        .question(about: d, after: [.saveFailed(d, .collision(path: taken.filePath))]))
    #expect(third != second && third != first)
    #expect(routing.question == third)

    // The panel Save… opened is cancelled: that answers its question, once, and D stays open.
    #expect(routing.answer(.cancel, to: third) == [])
    #expect(routing.question == nil)
    #expect(routing.answer(.cancel, to: third) == [])
    #expect(routing.drafts.held == [d])
    #expect((routing.watch(of: d) != nil) == true)
    #expect(try listing(fixture.folder.url.filePath).filter { $0.hasSuffix(".tack") } == ["A.tack", "C.tack"])

    // With a quit waiting on the question, only its Cancel cancels the quit: on the sheet first,
    // then, for another quit, in the panel the sheet led to.
    var asked = [first, second, third]
    for _ in ["the sheet", "the panel"] {
        let question = try #require(routing.requestQuit().waiting?.question(about: d))
        #expect(!asked.contains(question))
        asked.append(question)
        #expect(routing.cancelQuit() == [])
        #expect(routing.question == question)
        #expect(routing.offersCancelQuit == false)
        #expect(routing.answer(.cancel, to: question) == [.replyToQuit(false)])
        #expect(routing.question == nil)
        #expect(routing.answer(.cancel, to: question) == [])
        #expect(routing.cancelQuit() == [])
        routing.quitReplied()
    }
    #expect(routing.drafts.held == [d])
}

/// What keeps a temporary board's folder out of the Trash, put there and taken away again.
private enum TrashObstacle: CaseIterable {
    /// The bin holds a folder of the same name that is not empty: the move fails.
    case sameNameInBin
    /// The board's folder holds a file that is not the board's: the store refuses to give the folder.
    case strayFile

    /// Puts it in the way of the board `id`, and gives the failure it leads to.
    func place(before id: DraftID, in bin: TrashBin, _ fixture: HeldDraftsFixture) throws -> TrashFailure {
        let folder = fixture.draftFolder(id)
        switch self {
        case .sameNameInBin:
            try FileManager.default.createDirectory(atPath: bin.folder.path(id.rawValue), withIntermediateDirectories: false)
            try Data("keep".utf8).write(to: URL(filePath: bin.folder.path("\(id.rawValue)/notes.txt")))
            return .notMoved(path: folder.filePath, reason: "Directory not empty")
        case .strayFile:
            try Data("stray".utf8).write(to: folder.appending(path: ".DS_Store"))
            return .refused(.notADraft(folder: folder.filePath, .holdsMore([".DS_Store"])))
        }
    }

    func clear(from id: DraftID, in bin: TrashBin, _ fixture: HeldDraftsFixture) throws {
        switch self {
        case .sameNameInBin: try FileManager.default.removeItem(atPath: bin.folder.path(id.rawValue))
        case .strayFile: try FileManager.default.removeItem(at: fixture.draftFolder(id).appending(path: ".DS_Store"))
        }
    }
}

@Test("T5: a move to the Trash that fails answers a waiting quit no, once, says why on its own board, and leaves the sheet of another board whose close waits on it, whether that board's close or the quit asked first; the sheet's answer then saves the board and closes its window", arguments: [true, false])
func falseQuitReplyKeepsIndependentSheet(closeFirst: Bool) throws {
    let fixture = try HeldDraftsFixture()
    let bin = try TrashBin()
    var routing = DraftRouting(store: fixture.store)
    let d = try fixture.hold("a.png", &routing)
    let e = try fixture.hold("b.png", &routing)
    let f = try TrashObstacle.sameNameInBin.place(before: e, in: bin, fixture)

    let asked: CloseQuestion
    if closeFirst {
        asked = try #require(routing.close(d).question(about: d))
        #expect(routing.requestQuit() == .later([]))
    } else {
        asked = try #require(routing.requestQuit().waiting?.question(about: d))
        #expect(routing.close(d) == [])
    }
    let trash = try #require(routing.begin(.trash, on: e).operation)
    #expect(routing.dispatch(trash) == true)
    #expect(routing.complete(trash.perform(movingToTrash: bin.move)) == [.trashFailed(e, f), .replyToQuit(false)])
    #expect(routing.question == asked)
    #expect(routing.offersCancelQuit == false)
    routing.quitReplied()
    #expect(routing.question == asked)
    #expect(routing.cancelQuit() == [])
    #expect(routing.drafts.held == [d, e])
    #expect(bin.moved == [])

    let s = fixture.url("S.tack")
    let save = try #require(routing.answer(.save(to: s), to: asked).onlyRun)
    let saved = routing.complete(save.perform(movingToTrash: noTrash))
    let receipt = try #require(saved.saveReceipt(of: d))
    #expect(saved == [.saved(d, receipt), .closeWindow(d)])
    #expect(receipt.board == s)
    #expect(routing.question == nil)
    #expect(routing.drafts.held == [e])
    #expect((routing.watch(of: d) == nil) == true)
    #expect((routing.watch(of: e) != nil) == true)
}

@Test("T5: a question only the quit asked is withdrawn when another board's move to the Trash fails, then the quit is answered no, once, and a close asked for meanwhile asks its own; nothing late about the question withdrawn does anything; a failed move of the board asked about, also after a save that failed, stops its close and the quit and asks nothing, and only a quit asked for afresh, and its own answer, tries again", arguments: TrashObstacle.allCases)
private func quitOnlyQuestionWithdrawsInOrder(obstacle: TrashObstacle) throws {
    // A and B, with nothing else waiting, then with C's close waiting too.
    for closesC in [false, true] {
        let fixture = try HeldDraftsFixture()
        let bin = try TrashBin()
        var routing = DraftRouting(store: fixture.store)
        let a = try fixture.hold("a.png", &routing)
        let b = try fixture.hold("b.png", &routing)
        let c = try fixture.hold("c.png", &routing)
        let failure = try obstacle.place(before: b, in: bin, fixture)

        let askedA = try #require(routing.requestQuit().waiting?.question(about: a))
        if closesC { #expect(routing.close(c) == []) }
        let trash = try #require(routing.begin(.trash, on: b).operation)
        let stopped = routing.complete(trash.perform(movingToTrash: bin.move))
        let expected: [SessionEffect] = [.trashFailed(b, failure), .withdraw(askedA), .replyToQuit(false)]
        let asksC = closesC ? stopped.question(about: c, after: expected) : nil
        #expect(stopped == expected + (asksC.map { [.prompt($0)] } ?? []))
        #expect((asksC != nil) == closesC)
        #expect(routing.question == asksC)
        routing.quitReplied()
        for late in [CloseAnswer.save(to: fixture.url("Late.tack")), .copy(to: fixture.url("Late.tack")), .trash, .cancel, .cancel] {
            #expect(routing.answer(late, to: askedA) == [])
            #expect(routing.question == asksC)
        }
        #expect(routing.drafts.held == [a, b, c])
        #expect(bin.moved == [])
        #expect(!FileManager.default.fileExists(atPath: fixture.folder.path("Late.tack")))

        if let asksC { #expect(routing.answer(.cancel, to: asksC) == []) }
        let askedAgain = try #require(routing.requestQuit().waiting?.question(about: a))
        #expect(askedAgain != askedA)
    }

    // D's own question answered Trash, for its close and for a quit, at once and after a save to a
    // name in use.
    for quits in [false, true] {
        for savesFirst in [false, true] {
            let fixture = try HeldDraftsFixture()
            let bin = try TrashBin()
            var routing = DraftRouting(store: fixture.store)
            let d = try fixture.hold("a.png", &routing)
            let e = try fixture.hold("b.png", &routing)
            let failure = try obstacle.place(before: d, in: bin, fixture)

            var asked = try #require((quits ? routing.requestQuit().waiting : routing.close(d))?.question(about: d))
            if savesFirst {
                let taken = fixture.url("A.tack")
                let save = try #require(routing.answer(.save(to: taken), to: asked).onlyRun)
                let again = try #require(routing.complete(save.perform(movingToTrash: noTrash))
                    .question(about: d, after: [.saveFailed(d, .collision(path: taken.filePath))]))
                #expect(again != asked)
                asked = again
            }
            let trash = try #require(routing.answer(.trash, to: asked).onlyRun)
            #expect(routing.dispatch(trash) == true)
            let done = trash.perform(movingToTrash: bin.move)
            #expect(routing.complete(done) == [.trashFailed(d, failure)] + (quits ? [.replyToQuit(false)] : []))
            #expect(routing.question == nil)
            #expect(routing.drafts.held == [d, e])
            #expect((routing.watch(of: d) != nil && routing.watch(of: e) != nil) == true)
            if quits { routing.quitReplied() }
            #expect(routing.offersCancelQuit == false)
            #expect(routing.cancelQuit() == [])

            // With nothing in the way any more, the answer and the operation given again do nothing.
            try obstacle.clear(from: d, in: bin, fixture)
            #expect(routing.answer(.trash, to: asked) == [])
            #expect(routing.dispatch(trash) == false)
            #expect(routing.complete(trash.perform(movingToTrash: bin.move)) == [])
            #expect(routing.complete(done) == [])
            #expect(bin.moved == [])
            #expect(routing.question == nil)

            // Only a quit asked for now asks about D, and only its answer moves D.
            let fresh = try #require(routing.requestQuit().waiting?.question(about: d))
            #expect(fresh != asked)
            #expect(bin.moved == [])
            let retry = try #require(routing.answer(.trash, to: fresh).onlyRun)
            let asksE = try #require(routing.complete(retry.perform(movingToTrash: bin.move)).question(about: e, after: [.trashed(d)]))
            #expect(routing.question == asksE)
            #expect(bin.moved == [fixture.store.root.appending(path: d.rawValue, directoryHint: .isDirectory).filePath])
            #expect(routing.drafts.held == [e])
        }
    }
}

@Test("T5: a quit waiting on a write alone, asked for twice, shows no question and is cancelled by itself, once; the write goes on, and after it only a board whose own close waits is asked about; a board in the Trash had its window closed with it")
func cancelSheetlessTrashWait() throws {
    let fixture = try HeldDraftsFixture()
    let bin = try TrashBin()
    var routing = DraftRouting(store: fixture.store)
    let d = try fixture.hold("a.png", &routing)
    let e = try fixture.hold("b.png", &routing)

    let trash = try #require(routing.begin(.trash, on: e).operation)
    #expect(routing.dispatch(trash) == true)
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.question == nil)
    #expect(routing.offersCancelQuit == true)
    #expect(routing.cancelQuit() == [.replyToQuit(false)])
    #expect(routing.cancelQuit() == [])
    #expect(routing.offersCancelQuit == false)
    routing.quitReplied()
    #expect(routing.complete(trash.perform(movingToTrash: bin.move)) == [.trashed(e)])
    #expect(bin.moved == [fixture.store.root.appending(path: e.rawValue, directoryHint: .isDirectory).filePath])
    #expect((routing.watch(of: e) == nil) == true)
    #expect(routing.close(e) == [])
    #expect(routing.question == nil)
    #expect(routing.drafts.held == [d])

    // D's close waits on its add beside the quit: the quit cancelled, D is still asked about, once.
    let drop = fixture.drop("c.png")
    let add = try #require(routing.begin(.add(drop), on: d).operation)
    #expect(routing.close(d) == [])
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.offersCancelQuit == true)
    #expect(routing.cancelQuit() == [.replyToQuit(false)])
    #expect(routing.cancelQuit() == [])
    routing.quitReplied()
    let done = add.perform(movingToTrash: noTrash)
    let added = try fixture.added(drop, to: d)
    let asked = try #require(routing.complete(done).question(about: d, after: [.added(d, added)]))
    #expect(routing.question == asked)
    #expect(routing.offersCancelQuit == false)
    #expect(routing.complete(done) == [])
    #expect(routing.answer(.cancel, to: asked) == [])
    #expect(routing.question == nil)
    #expect(routing.drafts.held == [d])
}

@Test("T5: a quit asked for again joins the one waiting, also between its answer and the app telling AppKit: each quit is answered once, no when a question is cancelled, yes once the last board is saved, though its completion and its window's close come again; a board saved since, also one gone from its place, is not asked about, and with no temporary board the app quits at once; once a quit is answered yes, no board is made or reopened")
func deferredQuitRepliesOnce() throws {
    let fixture = try HeldDraftsFixture()
    var routing = DraftRouting(store: fixture.store)
    let a = try fixture.hold("c.png", &routing)
    let d = try fixture.hold("a.png", &routing)
    let e = try fixture.hold("b.png", &routing)

    // A is saved from its own window, and the board it was saved as is then gone.
    let savedAs = fixture.url("Gone.tack")
    let saveA = try #require(routing.begin(.save(to: savedAs), on: a).operation)
    #expect(routing.complete(saveA.perform(movingToTrash: noTrash)) == [.saved(a, DraftSaved(board: savedAs, folderLeft: nil))])
    try FileManager.default.removeItem(at: savedAs)

    let askedD = try #require(routing.close(d).question(about: d))
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.question == askedD)
    let d1 = fixture.url("D.tack")
    let saveD = try #require(routing.answer(.save(to: d1), to: askedD).onlyRun)
    let doneD = saveD.perform(movingToTrash: noTrash)
    let savedD: [SessionEffect] = [.saved(d, DraftSaved(board: d1, folderLeft: nil)), .closeWindow(d)]
    let askedE = try #require(routing.complete(doneD).question(about: e, after: savedD))
    #expect(routing.question == askedE)

    // Answered no; asked for before AppKit is told, the quit is the same one, and asks nothing.
    #expect(routing.answer(.cancel, to: askedE) == [.replyToQuit(false)])
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.question == nil)
    #expect(routing.answer(.cancel, to: askedE) == [])
    #expect(routing.complete(doneD) == [])
    #expect(routing.close(d) == [])
    routing.quitReplied()

    // Asked for while E's add runs, the next quit asks about E once the add ends.
    let drop = fixture.drop("c.png")
    let add = try #require(routing.begin(.add(drop), on: e).operation)
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.question == nil)
    let doneAdd = add.perform(movingToTrash: noTrash)
    let added = try fixture.added(drop, to: e)
    let askedAgain = try #require(routing.complete(doneAdd).question(about: e, after: [.added(e, added)]))
    #expect(askedAgain != askedE)
    #expect(routing.requestQuit() == .later([]))
    let e1 = fixture.url("E.tack")
    let saveE = try #require(routing.answer(.save(to: e1), to: askedAgain).onlyRun)
    let doneE = saveE.perform(movingToTrash: noTrash)
    #expect(routing.complete(doneE) == [.saved(e, DraftSaved(board: e1, folderLeft: nil)), .replyToQuit(true)])

    // Answered yes, before AppKit is told: the quit asked for again, and E's completion and its
    // window's close given again, answer nothing more.
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.cancelQuit() == [])
    #expect(routing.offersCancelQuit == false)
    #expect(routing.complete(doneE) == [])
    #expect(routing.close(e) == [.closeWindow(e)])
    #expect(routing.close(e) == [])
    #expect(routing.requestQuit() == .later([]))
    #expect(routing.question == nil)
    #expect(routing.drafts.held == [])
    #expect(routing.retired == [a: .saved(board: savedAs), d: .saved(board: d1), e: .saved(board: e1)])
    #expect(try BoardFolder.open(at: e1).read() == added.board)
    routing.quitReplied()

    // Answered yes, the app is going: no board is made or reopened, and the quit asked for again is
    // answered at once, as no reply is left to come.
    let left = try fixture.store.createDraft([fixture.request("a.png")]).draft.id
    #expect(routing.start([fixture.request("a.png")]) == [.refused(.quitting)])
    #expect(routing.reopen(left) == [.refused(.quitting)])
    #expect(routing.requestQuit() == .now)

    var none = DraftRouting(store: fixture.store)
    #expect(none.requestQuit() == .now)
    #expect(none.cancelQuit() == [])
    #expect(none.start([fixture.request("a.png")]) == [.refused(.quitting)])
    #expect(none.reopen(left) == [.refused(.quitting)])
    #expect(none.requestQuit() == .now)
}

@Test("T5: a quit waits for a temporary board being made, though the board's files are written: given then, the board is held once and asked about, and cancelled, the quit leaves it to be found again; a board given after the quit was cancelled opens unasked, its round kept; one that could not be made says why and stops the quit, whose own question is withdrawn; no other board is made or reopened while a quit waits")
func firstImportCannotOutrunQuit() throws {
    let fixture = try HeldDraftsFixture()

    let d = try {
        var routing = DraftRouting(store: fixture.store)
        let left = try fixture.store.createDraft([fixture.request("b.png")]).draft.id
        let made = try #require(routing.start([fixture.request("a.png")]).onlyOpening).perform()
        #expect(routing.requestQuit() == .later([]))
        #expect(routing.requestQuit() == .later([]))
        #expect(routing.question == nil)
        #expect(routing.offersCancelQuit == true)
        #expect(routing.start([fixture.request("c.png")]) == [.refused(.quitting)])
        #expect(routing.reopen(left) == [.refused(.quitting)])

        let effects = routing.opened(made)
        let d = try #require(routing.drafts.held.first)
        let shown = routing.question
        let asked = try #require(shown)
        let board = try fixture.board(d)
        let first = AddedRound(board: board, round: try #require(board.rounds.first), thumbnailWarnings: [])
        #expect(effects == [.opened(d, first: first), .session(.prompt(asked))])
        #expect(asked.draft == d)
        #expect(board.revision == Revision(1))
        #expect(routing.opened(made) == [])
        #expect(routing.drafts.held == [d])
        #expect(routing.answer(.cancel, to: asked) == [.replyToQuit(false)])
        #expect(routing.cancelQuit() == [])
        routing.quitReplied()
        #expect(routing.drafts.held == [d])
        #expect((routing.reopen(left).onlyOpening != nil) == true)
        return d
    }()

    // Left by that process, D is found with its round, and opens again.
    var next = DraftRouting(store: fixture.store)
    let before = try fixture.files(d)
    #expect(next.opened(try #require(next.reopen(d).onlyOpening).perform()) == [.opened(d, first: nil)])
    #expect(try fixture.files(d) == before)

    // D saved while another board is being made: the quit waits for that one, then asks about it.
    let makingE = try #require(next.start([fixture.request("b.png")]).onlyOpening)
    let askedD = try #require(next.requestQuit().waiting?.question(about: d))
    let saveD = try #require(next.answer(.save(to: fixture.url("D.tack")), to: askedD).onlyRun)
    let savedD = next.complete(saveD.perform(movingToTrash: noTrash))
    #expect(savedD == [.saved(d, DraftSaved(board: fixture.url("D.tack"), folderLeft: nil))])
    #expect(next.offersCancelQuit == true)
    let openedE = next.opened(makingE.perform())
    let e = try #require(next.drafts.held.first)
    let shownE = next.question
    let askedE = try #require(shownE)
    #expect(askedE.draft == e && openedE.last == .session(.prompt(askedE)) && openedE.count == 2)
    let saveE = try #require(next.answer(.save(to: fixture.url("E.tack")), to: askedE).onlyRun)
    #expect(next.complete(saveE.perform(movingToTrash: noTrash)) == [.saved(e, DraftSaved(board: fixture.url("E.tack"), folderLeft: nil)), .replyToQuit(true)])

    // The quit cancelled while F is being made: F opens unasked, with its round.
    var cancelled = DraftRouting(store: fixture.store)
    let madeF = try #require(cancelled.start([fixture.request("c.png")]).onlyOpening).perform()
    #expect(cancelled.requestQuit() == .later([]))
    #expect(cancelled.cancelQuit() == [.replyToQuit(false)])
    #expect(cancelled.cancelQuit() == [])
    cancelled.quitReplied()
    let openedF = cancelled.opened(madeF)
    let f = try #require(cancelled.drafts.held.first)
    let boardF = try fixture.board(f)
    #expect(openedF == [.opened(f, first: AddedRound(board: boardF, round: try #require(boardF.rounds.first), thumbnailWarnings: []))])
    #expect(cancelled.question == nil)
    #expect(try boardF.rounds[0].panels.map { try fileBytes("\(fixture.boardURL(f).filePath)/\($0.image.path)") } == [fileBytes(fixture.folder.path("c.png"))])

    // A board that could not be made stops the quit, its error first.
    let plain = fixture.folder.path("plain.png")
    try Data("just text\n".utf8).write(to: URL(filePath: plain))
    let notMade = DraftEffect.refused(.notMade(.tack(.notAnImage(path: plain))))
    var failing = DraftRouting(store: fixture.store)
    let failed = try #require(failing.start([fixture.request("plain.png")]).onlyOpening).perform()
    #expect(failing.requestQuit() == .later([]))
    #expect(failing.opened(failed) == [notMade, .session(.replyToQuit(false))])
    failing.quitReplied()
    #expect(failing.drafts.held == [])

    // So it does with a question open: one only the quit asked is withdrawn first, and one a close
    // waits on stays open. A board that could not be reopened stops nothing.
    let g = try fixture.hold("a.png", &failing)
    let gone = try fixture.store.makeDraftFolder()
    for closes in [false, true] {
        let making = try #require(failing.start([fixture.request("plain.png")]).onlyOpening)
        let reopening = try #require(failing.reopen(gone).onlyOpening)
        let askedG = try #require(failing.requestQuit().waiting?.question(about: g))
        if closes { #expect(failing.close(g) == []) }
        let missing = DraftStoreError.notADraft(folder: fixture.draftFolder(gone).filePath, .recordMissing)
        #expect(failing.opened(reopening.perform()) == [.refused(.notReopened(.temporaryBoard(missing)))])
        #expect(failing.question == askedG)
        #expect(failing.opened(making.perform()) == [notMade] + (closes ? [] : [.session(.withdraw(askedG))]) + [.session(.replyToQuit(false))])
        #expect(failing.question == (closes ? askedG : nil))
        failing.quitReplied()
        #expect(failing.drafts.held == [g])
    }
}

extension Array where Element == AppEffect {
    /// The opening of effects that are one board to make or reopen and nothing else, or nil.
    fileprivate var onlyOpening: DraftOpening? {
        guard count == 1, case .open(let opening) = self[0] else { return nil }
        return opening
    }
}

extension Array where Element == AppEffect {
    /// The window, temporary board and watcher of the one temporary board these effects open, or nil.
    fileprivate var openedDraft: (window: WindowID, draft: DraftID, watch: WatchGeneration)? {
        for case .window(.openDraft(let window, let draft, _, let watch, _, _)) in self { return (window, draft, watch) }
        return nil
    }

    /// The window and watcher of the one saved board these effects open, or nil.
    fileprivate var openedBoard: (window: WindowID, watch: WatchGeneration)? {
        for case .window(.openBoard(let window, _, let watch, _, _)) in self { return (window, watch) }
        return nil
    }

    /// The blank board these effects show, or nil.
    fileprivate var shownBlankBoard: WindowID? {
        for case .window(.showBlankBoard(let window, _)) in self { return window }
        return nil
    }

    /// The one lookup these effects ask for, done now with the temporary boards `drafts`, or nil.
    fileprivate func lookedUp(_ drafts: DraftOwnership) -> (request: OpenRequest, resolution: Resolution)? {
        guard count == 1 else { return nil }
        switch self[0] {
        case .window(.resolve(let request, let url)): return (request, Resolution(url, drafts: drafts))
        case .window(.lookUp(let request, let offer, let target)): return (request, Resolution(offer, on: target, drafts: drafts))
        default: return nil
        }
    }

    /// The question these effects ask, or nil.
    fileprivate var question: CloseQuestion? {
        for case .ask(let question, _, _) in self { return question }
        return nil
    }

    /// The boards these effects add to the system's recent boards.
    fileprivate var recents: [URL] {
        compactMap { effect in
            guard case .window(.noteRecent(let board)) = effect else { return nil }
            return board
        }
    }
}

/// AppRouting with the app's part around it: the lookups, openings and writes it asks for are done at
/// once, one after another, as the app's queues do them, what came of each is given back, and every
/// other effect is kept for the test. A window's board is read by a real watcher.
private final class AppDriver {
    let fixture: HeldDraftsFixture
    let bin: TrashBin
    var routing: AppRouting
    /// Whether Tack is active.
    var active = true
    /// The key window.
    var key: WindowID?
    /// The files made of images pasted.
    private(set) var pastedFiles: [PastedFile] = []
    /// What each board window reads: its board's path, its watcher now and its BoardStatus.
    private var boards: [WindowID: (path: String, watch: WatchGeneration, status: BoardStatus)] = [:]

    init(_ fixture: HeldDraftsFixture, bench: Bool = false) throws {
        self.fixture = fixture
        bin = try TrashBin()
        routing = AppRouting(bench: bench, store: fixture.store)
    }

    /// Does the lookups `effects` ask for and gives what they lead to, openings and writes not done.
    func lookUp(_ effects: [AppEffect]) -> [AppEffect] {
        effects.flatMap { effect in
            switch effect {
            case .window(.resolve(let request, let url)):
                return routing.resolved(request, Resolution(url, drafts: routing.drafts), active: active)
            case .window(.lookUp(let request, let offer, let target)):
                return routing.resolved(request, Resolution(offer, on: target, drafts: routing.drafts), active: active)
            default:
                return [effect]
            }
        }
    }

    /// Does all the work `effects` ask for, and what that leads to, and gives the other effects, in order.
    func run(_ effects: [AppEffect]) -> [AppEffect] {
        var waiting = effects
        var others: [AppEffect] = []
        while !waiting.isEmpty {
            let effect = waiting.removeFirst()
            switch effect {
            case .window(.resolve), .window(.lookUp): waiting += lookUp([effect])
            case .open(let opening): waiting += routing.opened(opening.perform(), active: active)
            case .write(let operation): waiting += routing.completed(operation.perform(movingToTrash: bin.move), key: key)
            case .copy(let copy): waiting += routing.copied(copy.perform(), key: key)
            case .picture(let picture): waiting += routing.pictured(picture.perform())
            case .change(let write): waiting += routing.changed(write.perform())
            case .add(let write): waiting += routing.added(write.perform())
            case .convert(let paste):
                let completed = paste.perform()
                if case .success(let file) = completed.outcome { pastedFiles.append(file) }
                waiting += routing.converted(completed, active: active)
            case .discard(let file): file.remove()
            case .scan(let scan): waiting += routing.recovered(scan.perform(), active: active)
            case .trash(let trash): waiting += routing.trashed(trash.perform(movingToTrash: bin.move))
            // The window keeps what was dropped on it, to undo.
            case .dropped: break
            default:
                follow(effect)
                others.append(effect)
                // The app tells routing of every window that closes, also those routing closed.
                switch effect {
                case .window(.close(let window)), .window(.replace(let window, with: _, path: _, watch: _, key: _)):
                    waiting += routing.closed(window)
                default: break
                }
            }
        }
        return others
    }

    /// Whether each of the files made of images pasted is there still.
    var pastedFilesStay: [Bool] { pastedFiles.map { FileManager.default.fileExists(atPath: $0.url.filePath) } }

    private func follow(_ effect: AppEffect) {
        switch effect {
        case .window(.openBoard(let window, let path, let watch, _, _)), .window(.openDraft(let window, _, let path, let watch, _, _)):
            boards[window] = (path, watch, BoardStatus())
        case .window(.replace(let window, let other, let path, let watch, _)):
            boards[window] = nil
            boards[other] = (path, watch, BoardStatus())
        case .window(.watchAgain(let window, let watch)): boards[window]?.watch = watch
        case .window(.close(let window)): boards[window] = nil
        default: break
        }
    }

    /// Reads the board of `window` with a watcher and gives what routing makes of the reading.
    func read(_ window: WindowID) throws -> [AppEffect] {
        var board = try #require(boards[window])
        let reading = try readings(of: board.path)[0]
        _ = board.status.apply(reading)
        boards[window] = board
        return run(routing.read(reading, by: board.watch, in: window, status: board.status))
    }

    /// Has the window, which read its board, type `name` for its first sheet and leave the field, and gives what routing
    /// makes of that: the name is not written yet.
    func rename(in window: WindowID, to name: String) throws -> [AppEffect] {
        var editing = SheetEditing()
        editing.begin(.initial, in: try #require(boards[window]).status)
        editing.type(name)
        guard case .write(let change) = editing.commit(leaving: true) else { preconditionFailure("\(name) is nothing to write") }
        return routing.change(change, on: window)
    }

    /// Has the window, which read its board, type `name` for its first sheet, press Return, type `rest` while the name is
    /// written and leave the field, and gives what routing makes of each.
    func rename(in window: WindowID, to name: String, then rest: String) throws -> (name: [AppEffect], rest: [AppEffect]) {
        var editing = SheetEditing()
        editing.begin(.initial, in: try #require(boards[window]).status)
        editing.type(name)
        let first = try #require(editing.commit(leaving: false).change)
        let given = routing.change(first, on: window)
        editing.type(rest)
        return (given, routing.change(try #require(editing.commit(leaving: true).change), on: window))
    }

    /// Has the plus pressed in the window, which read its board, and gives what routing makes of that.
    func pressPlus(in window: WindowID) throws -> [AppEffect] {
        var editing = SheetEditing()
        guard let change = editing.makeSheet(in: try #require(boards[window]).status, answered: 0) else {
            preconditionFailure("the window \(window) shows no board")
        }
        return routing.change(change, on: window)
    }

    /// Launches with no board to open and gives the blank board shown.
    func launch() throws -> WindowID {
        try #require(run(routing.untitled()).shownBlankBoard)
    }
}

@Test("T1: images dropped on the blank board, or picked from it, make one temporary board each time, one row in the order offered, repeats and an = in a name kept; its window opens at the blank board's frame, which closes once the board shows in it, and no recent board is added; a board that cannot be read yet leaves the blank board; a board made late opens without the keyboard when Tack is behind, or when the window that asked closed or asked for something else since; a board dropped on a temporary board opens apart and leaves it as it was")
func orderedPickerAndBlankBoardDrop() throws {
    let fixture = try HeldDraftsFixture()
    try writeImage(fixture.folder.path("B.png"), width: 5, height: 4, shade: 31)
    try writeImage(fixture.folder.path("a=b.png"), width: 4, height: 5, shade: 32)
    let names = ["B.png", "a=b.png", "B.png"]
    let offer = names.map { OfferedItem.url(fixture.url($0)) }
    let saved = fixture.url("A.tack")
    var made: [DraftID] = []
    for dropped in [false, true] {
        let app = try AppDriver(fixture)
        let blankBoard = try app.launch()
        let effects = app.run(dropped ? app.routing.drop(offer, on: blankBoard) : app.routing.pick(offer, from: blankBoard))
        let (window, draft, watch) = try #require(effects.openedDraft)
        let path = fixture.boardURL(draft).filePath
        #expect(effects == [.window(.openDraft(window, draft, path: path, watch: watch, screenOf: blankBoard, key: true))])
        let board = try fixture.board(draft)
        #expect(board.revision == Revision(1))
        try #require(board.rounds.count == 1)
        #expect(board.rounds[0].columns.value == 3)
        let panels = board.rounds[0].panels
        #expect(Set(panels.map(\.id)).count == 3)
        #expect(panels.map(\.label) == [nil, nil, nil])
        #expect(try panels.map { try fileBytes("\(path)/\($0.image.path)") } == names.map { try fileBytes(fixture.folder.path($0)) })

        // A first reading that fails leaves the blank board beside the window that says why.
        #expect(app.routing.windows == [blankBoard, window])
        let boardFile = fixture.boardURL(draft).appending(path: "board.json").filePath
        try #require(chmod(boardFile, 0) == 0)
        #expect(try app.read(window) == [])
        try #require(chmod(boardFile, 0o644) == 0)
        #expect(app.routing.windows == [blankBoard, window])
        #expect(try app.read(window) == [.window(.close(blankBoard))])
        #expect(try app.read(window) == [])
        #expect(app.routing.windows == [window])

        // A saved board dropped on the temporary board opens in a window of its own.
        let apart = app.run(app.routing.drop([.url(saved)], on: window))
        let (other, otherWatch) = try #require(apart.openedBoard)
        #expect(apart == [.window(.openBoard(other, path: saved.filePath, watch: otherWatch, screenOf: nil, key: true))])
        #expect(try app.read(other) == [.window(.noteRecent(saved))])
        #expect(app.routing.windows == [window, other])
        #expect(try fixture.board(draft) == board)
        made.append(draft)
    }
    #expect(Set(made).count == 2)
    #expect(try listing(fixture.store.root.filePath) == made.map(\.rawValue).sorted())

    // Made late, a board still opens, at no window's frame and without the keyboard, and the blank board stays.
    for since in ["the blank board closed", "the blank board asked again", "Tack is behind"] {
        let app = try AppDriver(fixture)
        let blankBoard = try app.launch()
        let opening = try #require(app.lookUp(app.routing.drop(offer, on: blankBoard)).onlyOpening, "\(since)")
        let made = opening.perform()
        var left = [blankBoard]
        switch since {
        case "the blank board closed":
            #expect(app.routing.closed(blankBoard) == [])
            left = []
        case "the blank board asked again": _ = app.routing.pick([.url(saved)], from: blankBoard)
        default: app.active = false
        }
        let effects = app.run(app.routing.opened(made, active: app.active))
        let (window, draft, watch) = try #require(effects.openedDraft, "\(since)")
        let screenOf = since == "Tack is behind" ? blankBoard : nil
        #expect(effects == [.window(.openDraft(window, draft, path: fixture.boardURL(draft).filePath, watch: watch, screenOf: screenOf, key: false))], "\(since)")
        #expect(app.routing.windows == left + [window], "\(since)")
        #expect(try app.read(window) == (since == "Tack is behind" ? [.window(.close(blankBoard))] : []), "\(since)")
        #expect(app.routing.opened(made, active: true) == [], "\(since)")
    }

    // A board that could not be made says so on the window that asked, unless it was asked for something
    // else since, and in a window of its own once that window closed.
    let gone = fixture.url("gone.png")
    let failure = WindowNews.notOpened(.notMade(.tack(.imageNotFound(path: gone.filePath))))
    let words = try #require(failure.message)
    for since in ["nothing", "the blank board asked again", "the blank board closed"] {
        let app = try AppDriver(fixture)
        let blankBoard = try app.launch()
        try writeImage(gone.filePath, width: 3, height: 2, shade: 33)
        let opening = try #require(app.lookUp(app.routing.pick([.url(gone)], from: blankBoard)).onlyOpening, "\(since)")
        try #require(unlink(gone.filePath) == 0)
        let failed = opening.perform()
        switch since {
        case "the blank board asked again":
            #expect(app.run(app.routing.pick([.notAFile], from: blankBoard)) == [.window(.refuse(.filesOnly, on: blankBoard))])
            #expect(app.routing.opened(failed, active: true) == [])
        case "the blank board closed":
            #expect(app.routing.closed(blankBoard) == [])
            #expect(app.routing.opened(failed, active: true).problem(saying: words) != nil)
        default:
            #expect(app.routing.opened(failed, active: true) == [.window(.say(failure, on: blankBoard))])
        }
    }

    // What came of making a board is written out from here: the store gives no way to bring either about.
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    /// A request from the blank board that has led to a board being made.
    func making() throws -> OpenRequest {
        let picked = app.routing.pick([.url(fixture.url("a.png"))], from: blankBoard)
        guard case .window(.lookUp(let request, _, _))? = picked.first else { preconditionFailure("\(picked) looks nothing up") }
        let opening = app.lookUp(picked).onlyOpening
        _ = try #require(opening)
        return request
    }

    // A board made whose thumbnails could not be written says so on its window, in the order of its images.
    let pair = [OfferedItem.url(fixture.url("a.png")), .url(fixture.url("b.png"))]
    let (_, draft, _) = try #require(app.run(app.routing.pick(pair, from: blankBoard)).openedDraft)
    let board = try fixture.board(draft)
    let round = try #require(board.rounds.first)
    let warnings = round.panels.map { panel in
        let path = "\(fixture.boardURL(draft).filePath)/thumbnails/v1/\(panel.image.digest.rawValue).rgba"
        return ThumbnailWarning(image: panel.image, error: .io(operation: "create", path: path, errno: ENOSPC))
    }
    #expect(warnings.count == 2)
    let first = AddedRound(board: board, round: round, thumbnailWarnings: warnings)
    let effects = app.routing.take([.opened(draft, first: first)], for: try making(), active: true)
    let (window, _, watch) = try #require(effects.openedDraft)
    #expect(effects == [
        .window(.openDraft(window, draft, path: fixture.boardURL(draft).filePath, watch: watch, screenOf: blankBoard, key: true)),
        .window(.say(.added(warnings), on: window)),
        .dropped(try #require(SheetPieces(round: round.id, on: board)), on: window),
    ])
    #expect(WindowNews.added(warnings).message == "Images added. Some previews couldn’t be saved.")
    #expect(WindowNews.added(warnings).details == round.panels.map(\.image).map {
        "\($0.path): create \(fixture.boardURL(draft).filePath)/thumbnails/v1/\($0.digest.rawValue).rgba: No space left on device"
    }.joined(separator: "\n"))

    // A board not made whose folder stays says so in a window of its own when the blank board was asked for
    // something else since, whose answer stands.
    let request = try making()
    let left = try fixture.store.reserveDraft()
    try Data("kept".utf8).write(to: left.folder.appending(path: "notes.txt"))
    let behind = OpeningRefusal.notMade(left.discard(after: .tack(.imageNotFound(path: gone.filePath)), createdBoard: nil))
    #expect(app.run(app.routing.pick([.notAFile], from: blankBoard)) == [.window(.refuse(.filesOnly, on: blankBoard))])
    let said = app.routing.take([.refused(behind)], for: request, active: true)
    #expect(said.problem(saying: behind.message) != nil)
    #expect(behind.message.contains("\(left.folder.filePath) stays: "))
}

@Test("T1: an offer is looked at again when it is dropped, whatever the hover over it said, and refused as a whole, on the window it was dropped on, in words that name the item and the reason: more than one board, what is not a file here, a folder, an image gone since, images on a saved board; images the import refuses, beside a good one, start no temporary board and add no round; every window and board stays as it was")
func dropRechecksWholeOffer() throws {
    let fixture = try HeldDraftsFixture()
    let folder = fixture.folder
    #expect(try tack("new", "B.tack", in: folder).status == 0)
    try FileManager.default.createDirectory(atPath: folder.path("F"), withIntermediateDirectories: false)
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    let (saved, _) = try #require(app.run(app.routing.request(fixture.url("A.tack"))).openedBoard)
    let (window, draft, _) = try #require(app.run(app.routing.drop([.url(fixture.url("a.png"))], on: blankBoard)).openedDraft)
    let windows = [blankBoard, saved, window]
    #expect(app.routing.windows == windows)
    let files = try fixture.files(draft)
    /// The board's record names the last drop begun, so an add refused once it began leaves another.
    func unchanged(_ what: String, begun: Bool = false) throws {
        #expect(app.routing.windows == windows, "\(what)")
        #expect(app.routing.drafts.held == [draft], "\(what)")
        #expect(try listing(fixture.store.root.filePath) == [draft.rawValue], "\(what)")
        #expect(try fixture.files(draft).suffix(begun ? 1 : 2) == files.suffix(begun ? 1 : 2), "\(what)")
    }

    let a = OfferedItem.url(fixture.url("A.tack"))
    let image = OfferedItem.url(fixture.url("a.png"))
    let foreign = OfferedItem.url(URL(string: "file://elsewhere.example\(fixture.url("a.png").path(percentEncoded: true))")!)
    let refused: [(String, [OfferedItem], DropRefusal)] = [
        ("two boards", [a, .url(fixture.url("B.tack"))], .oneBoardOnly),
        ("a board and an image", [a, image], .oneBoardOnly),
        ("nothing", [], .filesOnly),
        ("a promised file", [.notAFile], .filesOnly),
        ("an image and a promised file", [image, .notAFile], .filesOnly),
        ("another host's file", [foreign], .filesOnly),
        ("a folder", [image, .url(fixture.url("F"))], .folder(path: folder.path("F"))),
    ]
    for (what, offer, refusal) in refused {
        for target in windows {
            #expect(app.run(app.routing.drop(offer, on: target)) == [.window(.refuse(refusal, on: target))], "\(what)")
        }
        try unchanged(what)
    }
    // Its window has not read it, so it shows no sheet for them.
    #expect(app.run(app.routing.drop([image], on: saved)) == [.window(.refuse(.noSheetShown, on: saved))])

    // The hover tells by the names alone what a drop does; the drop looks at the files again.
    let passing = folder.path("P.png")
    try writeImage(passing, width: 3, height: 2, shade: 9)
    let hovered: [(WindowID, [OfferedItem], DropHint)] = [
        (blankBoard, [.url(URL(filePath: passing))], DropHint(text: "Start Temporary Board", takes: true)),
        (window, [.url(URL(filePath: passing))], DropHint(text: "Add as New Round", takes: true)),
        (window, [a], DropHint(text: "Open Board", takes: true)),
        (saved, [image], DropHint(text: "Add as New Round", takes: true)),
        (blankBoard, [a, image], DropHint(text: "Drop one board by itself, or drop images together.", takes: false)),
        (blankBoard, [image, .notAFile], DropHint(text: "Drop files from Finder. Save the image to disk first.", takes: false)),
        (blankBoard, [.url(URL(string: "https://example.com/a.png")!)], DropHint(text: "Drop files from Finder. Save the image to disk first.", takes: false)),
    ]
    for (target, offer, hint) in hovered { #expect(app.routing.hint(for: offer, over: target) == hint) }
    try #require(unlink(passing) == 0)
    let gone = DropRefusal.lookup(path: passing, errno: ENOENT)
    for target in windows {
        #expect(app.run(app.routing.drop([image, .url(URL(filePath: passing))], on: target)) == [.window(.refuse(gone, on: target))])
    }
    #expect(gone.message == "Can’t read ‘P.png’. No such file or directory.")
    #expect(gone.details == "\(passing): No such file or directory")
    try unchanged("an image gone since")

    // Images the import refuses, each beside a good one.
    try writeImage(folder.path("rotated.jpg"), width: 8, height: 6, type: .jpeg, properties: [kCGImagePropertyOrientation: 6])
    try writeImage(folder.path("wide.png"), width: 16385, height: 1)
    try writeImage(folder.path("whole.png"), width: 400, height: 300, shade: 11)
    let whole = try fileBytes(folder.path("whole.png"))
    try whole.prefix(whole.count / 2).write(to: fixture.url("cut.png"))
    let failures: [(String, TackError, String)] = [
        ("cut.png", .imageTruncated(path: folder.path("cut.png")), "\(folder.path("cut.png")) is cut short: it does not end with its format's end marker."),
        ("rotated.jpg", .imageNotUpright(path: folder.path("rotated.jpg"), orientation: 6), "\(folder.path("rotated.jpg")) has EXIF orientation 6; only 1 (up) is supported."),
        ("wide.png", .imageTooLarge(path: folder.path("wide.png"), width: 16385, height: 1), "\(folder.path("wide.png")) is 16385x1 px; each side must be at most 16384 px."),
    ]
    for (name, error, why) in failures {
        let offer = [image, .url(fixture.url(name))]
        let notMade = WindowNews.notOpened(.notMade(.tack(error)))
        #expect(app.run(app.routing.drop(offer, on: blankBoard)) == [.window(.say(notMade, on: blankBoard))], "\(name)")
        #expect(notMade.message == "Couldn’t start a temporary board. \(why)")
        let notAdded = WindowNews.notAdded(.tack(error), .notCommitted)
        #expect(app.run(app.routing.drop(offer, on: window)) == [.window(.say(notAdded, on: window))], "\(name)")
        #expect(notAdded.message == "Couldn’t add the images. \(why) No round was added.")
        try unchanged(name, begun: true)
    }

    // While a round is being added, another is not.
    let adding = app.lookUp(app.routing.drop([image], on: window))
    #expect(app.run(app.routing.drop([image], on: window)) == [.window(.say(.busy(.adding), on: window))])
    #expect(WindowNews.busy(.adding).message == "Still adding images. Try again when it finishes.")
    #expect(app.run(adding) == [.window(.say(.added([]), on: window))])
    #expect(try fixture.board(draft).revision == Revision(2))

    // An add that failed once its round was on the board says so, and the board is read again, once. No
    // disk failure here leaves one so: what the add gives then is written out.
    let late = DraftStoreError.tack(.io(operation: "flush", path: "\(fixture.boardURL(draft).filePath)/board.json", errno: EIO))
    let before = app.routing.draftRouting.watch(of: draft)
    let failed = app.routing.follow([.addFailed(draft, late, .committed)])
    try #require(failed.count == 2)
    #expect(failed[0] == .window(.say(.notAdded(late, .committed), on: window)))
    guard case .window(.watchAgain(window, let watch)) = failed[1] else { preconditionFailure("\(failed[1]) does not read the board again") }
    #expect(app.routing.draftRouting.watch(of: draft) == watch)
    #expect(watch != before)

    // One that left it unknown whether its round is on the board says what the record said then.
    let other = try #require(try fixture.board(draft).rounds.first).id
    let unread = DraftStoreError.tack(.io(operation: "open", path: "\(fixture.draftFolder(draft).filePath)/draft.json", errno: EACCES))
    let verdicts: [(DropCommit, String)] = [
        (.unreadable(unread), "What its record says can’t be read: \(unread.message)."),
        (.recordNamesOther(nil), "Its record names no round as the last begun on it."),
        (.recordNamesOther(.committed(other)), "Its record names another round as the last begun on it: \(other.rawValue)."),
    ]
    for (verdict, details) in verdicts {
        let unknown = WindowNews.notAdded(late, verdict)
        #expect(app.routing.follow([.addFailed(draft, late, verdict)]) == [.window(.say(unknown, on: window))])
        #expect(unknown.details == details)
        #expect(unknown.offers == [])
        #expect(unknown.message == "Couldn’t add the images. \(late.message). Whether a round was added is not known: look at the board before you add them again.")
    }

    // Add Again adds the images of the last add that failed, once they can be added, and only once.
    let repaired = [image, .url(fixture.url("wide.png"))]
    #expect(app.run(app.routing.drop(repaired, on: window)) == [.window(.say(.notAdded(.tack(failures[2].1), .notCommitted), on: window))])
    try writeImage(folder.path("wide.png"), width: 5, height: 2, shade: 12)
    #expect(app.run(app.routing.addAgain(on: window)) == [.window(.say(.added([]), on: window))])
    let added = try fixture.board(draft)
    #expect(added.revision == Revision(3))
    let sizes = [try #require(PixelSize(width: 3, height: 2)), try #require(PixelSize(width: 5, height: 2))]
    #expect(added.rounds.last?.panels.map(\.size) == sizes)
    #expect(app.routing.addAgain(on: window) == [])
    #expect(app.routing.addAgain(on: blankBoard) == [])

    // A volume that keeps no board is named with the board, in the store's words.
    let card = "/Volumes/CARD/Trip.tack"
    let words = "Cannot write “\(card)” on a FAT32 volume. Choose an APFS or Mac OS Extended volume."
    let volume = TackError.unsupportedVolume(path: card, format: "FAT32")
    #expect(DropRefusal.board(volume).message == "Can’t open ‘Trip.tack’. \(words)")
    #expect(WindowNews.notOpened(.notMade(.tack(volume))).message == "Couldn’t start a temporary board. \(words)")
}

extension Array where Element == AppEffect {
    /// The watcher of effects that read window `id` again and bring it to the front, key when `key`, and nothing else, or nil.
    fileprivate func watchedAgain(_ id: WindowID, key: Bool) -> WatchGeneration? {
        guard count == 2, case .window(.watchAgain(id, let watch)) = self[0], self[1] == .window(.orderFront(id, key: key)) else { return nil }
        return watch
    }

    /// The move to the Trash from recovery these effects ask for and nothing else, or nil.
    fileprivate var onlyTrash: RecoveryTrash? {
        guard count == 1, case .trash(let trash) = self[0] else { return nil }
        return trash
    }

    /// The scan these effects ask for and nothing else, or nil.
    fileprivate var onlyScan: RecoveryScan? {
        guard count == 1, case .scan(let scan) = self[0] else { return nil }
        return scan
    }

    /// The problem window these effects make with the words `message`, and nothing else, or nil.
    fileprivate func problem(saying message: String) -> WindowID? {
        guard count == 1, case .window(.showProblem(let id, message)) = self[0] else { return nil }
        return id
    }
}

@Test("T1: a temporary board has one window and one lease, however often and by whatever path it is asked for: asked for again, its window is read by another watcher and comes to the front, without the keyboard for a URL event; a lookup that found this process's own lease leads there too; only a board another holder has is busy, and it opens once when that holder lets go; a board put in the place of a temporary board is not opened, and in the place of one that is open it takes no images; no temporary board goes into recents")
func recordedReopenReusesLease() throws {
    let fixture = try HeldDraftsFixture()
    let d = try fixture.leave("a.png")
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    let opened = app.run(app.routing.request(fixture.boardURL(d)))
    let (window, _, watch) = try #require(opened.openedDraft)
    #expect(opened == [.window(.openDraft(window, d, path: fixture.boardURL(d).filePath, watch: watch, screenOf: nil, key: false))])
    #expect(try app.read(window) == [.window(.close(blankBoard))])
    #expect(app.routing.windows == [window])

    // Asked for again by its path, by a link and picked in Tack, from the blank board closed since.
    let link = fixture.url("pick")
    try #require(symlink(fixture.boardURL(d).filePath, link.filePath) == 0)
    var watches = [watch]
    for url in [fixture.boardURL(d), link] {
        let again = app.run(app.routing.request(url)).watchedAgain(window, key: false)
        #expect(again != nil && !watches.contains { $0 == again })
        watches += again.map { [$0] } ?? []
        #expect(app.routing.draftRouting.watch(of: d) == watches.last)
        #expect(try app.read(window) == [])
    }
    let picked = app.run(app.routing.pick([.url(link)], from: blankBoard))
    #expect(picked.watchedAgain(window, key: true) != nil)
    let reading = try readings(of: fixture.boardURL(d).filePath)[0]
    #expect(app.routing.read(reading, by: watch, in: window, status: BoardStatus()) == [])
    #expect(try app.read(window) == [])
    #expect(app.routing.windows == [window])
    #expect(app.routing.drafts.held == [d])
    #expect(throws: DraftStoreError.inUse(draft: fixture.draftFolder(d).filePath)) { try fixture.store.openDraft(d) }
    // Picked from a blank board New Board shows: that blank board closes once the window shows the board.
    let shown = try #require(app.run(app.routing.newBoard(minimized: [])).shownBlankBoard)
    #expect(app.run(app.routing.pick([.url(link)], from: shown)).watchedAgain(window, key: true) != nil)
    #expect(try app.read(window) == [.window(.close(shown))])
    #expect(app.routing.windows == [window])

    // A lookup made before F was held finds the lease this process took since: F's window shows.
    let f = try fixture.leave("b.png")
    let before = app.routing.drafts
    let (windowF, _, _) = try #require(app.run(app.routing.request(fixture.boardURL(f))).openedDraft)
    let late = app.routing.request(fixture.boardURL(f))
    guard case .window(.resolve(let request, let url)) = late.first else { preconditionFailure("\(late)") }
    let stale = Resolution(url, drafts: before)
    #expect(stale.intent == .busy(f))
    #expect(app.run(app.routing.resolved(request, stale, active: true)).watchedAgain(windowF, key: false) != nil)
    #expect(app.routing.drafts.held == [d, f])

    // Another holder's lease: said once for each request, where it was made, and nothing is held.
    let e = try fixture.leave("c.png")
    let held: Set<DraftID> = [d, f]
    do {
        let elsewhere = try fixture.store.openDraft(e)
        let busy = "This temporary board is open in another copy of Tack."
        let problem = try #require(app.run(app.routing.request(fixture.boardURL(e))).problem(saying: busy))
        #expect(app.routing.closed(problem) == [])
        #expect(app.run(app.routing.pick([.url(fixture.boardURL(e))], from: window)) == [.window(.say(.notOpened(.busy(e)), on: window))])
        #expect(app.routing.drafts.held == held)
        #expect(app.routing.windows == [window, windowF])
        withExtendedLifetime(elsewhere) {}
    }
    // Let go, and asked for twice before either outcome is given, it opens once.
    let one = try #require(app.lookUp(app.routing.request(fixture.boardURL(e))).onlyOpening)
    let two = try #require(app.lookUp(app.routing.pick([.url(fixture.boardURL(e))], from: window)).onlyOpening)
    let (windowE, _, _) = try #require(app.run([.open(one)]).openedDraft)
    #expect(app.run([.open(two)]).watchedAgain(windowE, key: true) != nil)
    #expect(app.routing.drafts.held == held.union([e]))
    #expect(app.routing.windows == [window, windowF, windowE])

    // Another board in the place of one nobody holds, put there before its lookup or just after it.
    let g = try fixture.leave("a.png")
    let replaced = DraftStoreError.notADraft(folder: fixture.draftFolder(g).filePath, .boardReplaced)
    let looked = try #require(app.lookUp(app.routing.pick([.url(fixture.boardURL(g))], from: window)).onlyOpening)
    try fixture.replaceBoard(of: g)
    #expect(app.run([.open(looked)]) == [.window(.say(.notOpened(.notReopened(.temporaryBoard(replaced))), on: window))])
    #expect(app.run(app.routing.pick([.url(fixture.boardURL(g))], from: window)) == [.window(.refuse(.temporaryBoard(replaced), on: window))])
    #expect(app.routing.drafts.held == held.union([e]))

    // In the place of D, which is held: its window shows again, and an add is refused.
    let aside = try fixture.replaceBoard(of: d)
    let files = [aside, fixture.boardURL(d)].map { $0.appending(path: "board.json").filePath }
    let bytes = try files.map(fileBytes)
    #expect(app.run(app.routing.request(fixture.boardURL(d))).watchedAgain(window, key: false) != nil)
    #expect(app.routing.drafts.held == held.union([e]))
    let mismatch = DraftStoreError.notADraft(folder: fixture.draftFolder(d).filePath, .boardReplaced)
    #expect(app.run(app.routing.drop([.url(fixture.url("c.png"))], on: window)) == [.window(.say(.notAdded(mismatch, .unreadable(mismatch)), on: window))])
    #expect(try files.map(fileBytes) == bytes)
    #expect(app.routing.windows == [window, windowF, windowE])

    // The board D's window showed, asked for where it is now, is a saved board with a window of its own.
    let (apart, _) = try #require(app.run(app.routing.request(aside)).openedBoard)
    #expect(app.routing.windows == [window, windowF, windowE, apart])

    // A URL that led to no board, whose window says so, leads to a temporary board since: that window
    // closes, whether the board opens or is open already.
    for (name, id) in [("later.tack", try fixture.leave("a.png")), ("again.tack", e)] {
        let alias = fixture.url(name)
        let (failed, _) = try #require(app.run(app.routing.request(alias)).openedBoard)
        #expect(try app.read(failed) == [])
        try #require(symlink(fixture.boardURL(id).filePath, alias.filePath) == 0)
        let led = app.run(app.routing.request(alias))
        #expect(led.last == .window(.close(failed)), "\(name)")
        #expect(led.count == (id == e ? 3 : 2), "\(name)")
        #expect(!app.routing.windows.contains(failed), "\(name)")
    }
    #expect(app.routing.drafts.held.count == 4)
    #expect(app.routing.windows.count == 5)
}

@Test("T3, T4: a save or a copy that cannot be made, as to a name in use, inside a board, at a path too long or of a board with nothing on it, says why on its window and leaves the temporary board, its window, its lease and what is at the place as they were; a copy, of a temporary board or a saved one, opens in a window of its own at the revision copied, goes into recents once it shows and goes its own way, and the board copied stays open as it was; a quit waits for a copy being made, and a copy that fails stops it")
func collisionAndIndependentCopy() throws {
    let fixture = try HeldDraftsFixture()
    let folder = fixture.folder
    let a = fixture.url("A.tack")
    #expect(try tack("add", "A.tack", "c.png", in: folder).status == 0)
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    let (window, d, watch) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: blankBoard)).openedDraft)
    #expect(try app.read(window) == [.window(.close(blankBoard))])
    let boardA = try fileBytes(folder.path("A.tack/board.json"))
    let boardD = try fixture.board(d)
    func unchanged(_ what: String) throws {
        #expect(app.routing.windows == [window], "\(what)")
        #expect(app.routing.drafts.held == [d], "\(what)")
        #expect(app.routing.draftRouting.watch(of: d) == watch, "\(what)")
        #expect(throws: DraftStoreError.inUse(draft: fixture.draftFolder(d).filePath), "\(what)") { try fixture.store.openDraft(d) }
        #expect(try fixture.board(d) == boardD, "\(what)")
        #expect(try fileBytes(folder.path("A.tack/board.json")) == boardA, "\(what)")
        #expect(try listing(a.filePath) == ["board.json", "images", "thumbnails"], "\(what)")
    }

    let child = a.appending(path: "Child.tack")
    let deep = folder.path("long") + String(repeating: "/" + String(repeating: "a", count: 200), count: 4)
    try FileManager.default.createDirectory(atPath: deep, withIntermediateDirectories: true)
    let long = URL(filePath: deep + "/" + String(repeating: "b", count: 60) + ".tack")
    func tooLong(_ operation: String) -> TackError { .io(operation: operation, path: long.filePath, errno: ENAMETOOLONG) }
    let refused: [(String, URL, save: SaveFailure, copy: SaveFailure)] = [
        ("a name in use", a, .collision(path: a.filePath), .collision(path: a.filePath)),
        ("inside a board", child, .unsafePlacement(destination: child.filePath, container: a.filePath),
         .unsafePlacement(destination: child.filePath, container: a.filePath)),
        ("a path too long", long, .failed(.tack(tooLong("move"))), .failed(.tack(tooLong("copy")))),
    ]
    for (what, place, save, copy) in refused {
        #expect(app.run(app.routing.save(window, to: place)) == [.window(.say(.notSaved(save), on: window))], "\(what)")
        #expect(app.run(app.routing.copy(window, to: place)) == [.window(.say(.notCopied(copy), on: window))], "\(what)")
        try unchanged(what)
    }
    #expect(try listing(deep) == [])

    // What each says, and what it offers.
    let words: [(WindowNews, String, [NewsOffer])] = [
        (.notSaved(.collision(path: a.filePath)), "Couldn’t save the board. ‘A.tack’ exists already. Choose another name or place.", []),
        (.notCopied(.collision(path: a.filePath)), "Couldn’t save a copy. ‘A.tack’ exists already. Choose another name or place.", []),
        (.notSaved(.unsafePlacement(destination: child.filePath, container: a.filePath)),
         "Couldn’t save the board. ‘Child.tack’ would be inside ‘A.tack’, where no board goes. Choose another place.", []),
        (.notSaved(.otherVolume(destination: "/Volumes/CARD/Trip.tack")),
         "This location is on another disk. Save a copy here or choose a location on this disk.", [.saveAs]),
        (.notSaved(.emptyBoard), "Couldn’t save the board. Nothing was ever added to it.", []),
        (.notSaved(.failed(.tack(.unsupportedVolume(path: "/Volumes/CARD/Trip.tack", format: "FAT32")))),
         "Couldn’t save the board. Cannot write “/Volumes/CARD/Trip.tack” on a FAT32 volume. Choose an APFS or Mac OS Extended volume.", []),
    ]
    for (news, message, offers) in words {
        #expect(news.message == message)
        #expect(news.offers == offers, "\(message)")
    }
    #expect(WindowNews.notSaved(.collision(path: a.filePath)).details == a.filePath)

    // The question a close asks says what failed before it, and offers a copy once a save or a copy could not
    // be made where it was chosen.
    #expect(CloseSheet.question == "Save this temporary board?")
    let sheets: [(WindowNews?, String, [CloseChoice])] = [
        (nil, "Saving moves this board. Share its new path with anyone adding to it.", [.save, .cancel, .moveToTrash]),
        (.notSaved(.collision(path: a.filePath)), "Couldn’t save the board. ‘A.tack’ exists already. Choose another name or place.",
         [.save, .cancel, .moveToTrash]),
        (.notSaved(.otherVolume(destination: "/Volumes/CARD/Trip.tack")),
         "This location is on another disk. Save a copy here or choose a location on this disk.", [.save, .saveAs, .cancel, .moveToTrash]),
        (.notCopied(.collision(path: a.filePath)), "Couldn’t save a copy. ‘A.tack’ exists already. Choose another name or place.",
         [.save, .saveAs, .cancel, .moveToTrash]),
    ]
    for (after, reason, choices) in sheets {
        #expect(CloseSheet(after: after).reason == reason)
        #expect(CloseSheet(after: after).choices == choices, "\(reason)")
    }
    #expect([CloseChoice.save, .saveAs, .cancel, .moveToTrash].map(\.title) == ["Save…", "Save As…", "Cancel", "Move to Trash"])

    // Only a board read and found with nothing on it is refused as empty: one that cannot be read is left to the move.
    let manifest = fixture.boardURL(d).appending(path: "board.json")
    let bytes = try fileBytes(manifest.filePath)
    try #require(chmod(manifest.filePath, 0) == 0)
    #expect(app.run(app.routing.save(window, to: a)) == [.window(.say(.notSaved(.collision(path: a.filePath)), on: window))])
    try #require(chmod(manifest.filePath, 0o644) == 0)
    try BoardFile.encode(.empty).write(to: manifest)
    #expect(app.run(app.routing.save(window, to: fixture.url("E.tack"))) == [.window(.say(.notSaved(.emptyBoard), on: window))])
    #expect(!FileManager.default.fileExists(atPath: folder.path("E.tack")))
    try bytes.write(to: manifest)
    try unchanged("after each refusal")

    // A copy of D opens beside it, with the keyboard as D's window has it, and goes its own way.
    let c = fixture.url("C.tack")
    app.key = window
    let copied = app.run(app.routing.copy(window, to: c))
    let (windowC, watchC) = try #require(copied.openedBoard)
    let receipt = BoardCopied(board: c, revision: Revision(1), flushFailed: nil, stagingLeft: nil)
    #expect(copied == [
        .window(.say(.copied(receipt), on: window)),
        .window(.openBoard(windowC, path: c.filePath, watch: watchC, screenOf: nil, key: true)),
    ])
    #expect(WindowNews.copied(receipt).message == "Copy saved as ‘C.tack’. The original stays open. Later changes won’t be shared.")
    #expect(WindowNews.copied(receipt).details == c.filePath)
    #expect(try app.read(windowC) == [.window(.noteRecent(c))])
    #expect(try app.read(windowC) == [])
    #expect(try BoardFolder.open(at: c).read() == boardD)
    #expect(app.run(app.routing.drop([.url(fixture.url("b.png"))], on: window)) == [.window(.say(.added([]), on: window))])
    #expect(try fixture.board(d).revision == Revision(2))
    #expect(try BoardFolder.open(at: c).read().revision == Revision(1))
    #expect(app.routing.drafts.held == [d])
    #expect(app.routing.windows == [window, windowC])
    #expect(throws: DraftStoreError.inUse(draft: fixture.draftFolder(d).filePath)) { try fixture.store.openDraft(d) }

    // The same from A, a saved board, whose window is behind.
    let (windowA, _) = try #require(app.run(app.routing.request(a)).openedBoard)
    #expect(try app.read(windowA) == [.window(.noteRecent(a))])
    #expect(app.run(app.routing.copy(windowA, to: c)) == [.window(.say(.notCopied(.collision(path: c.filePath)), on: windowA))])
    #expect(app.run(app.routing.copy(windowA, to: long)) == [.window(.say(.notCopied(.failed(.tack(tooLong("copy")))), on: windowA))])
    let c2 = fixture.url("C2.tack")
    let copiedA = app.run(app.routing.copy(windowA, to: c2))
    let (windowC2, watchC2) = try #require(copiedA.openedBoard)
    #expect(copiedA == [
        .window(.say(.copied(BoardCopied(board: c2, revision: Revision(1), flushFailed: nil, stagingLeft: nil)), on: windowA)),
        .window(.openBoard(windowC2, path: c2.filePath, watch: watchC2, screenOf: nil, key: false)),
    ])
    #expect(try app.read(windowC2) == [.window(.noteRecent(c2))])
    #expect(try tack("add", "A.tack", "b.png", in: folder).status == 0)
    #expect(try BoardFolder.open(at: c2).read().revision == Revision(1))
    #expect(app.routing.windows == [window, windowC, windowA, windowC2])

    // C2 moved away since, a copy made at its path shows in its window, and C2 is a board of its own where it
    // is now.
    let away = fixture.url("Away.tack")
    try #require(rename(c2.filePath, away.filePath) == 0)
    let over = app.run(app.routing.copy(windowA, to: c2))
    #expect(Array(over.dropFirst()).watchedAgain(windowC2, key: false) != nil)
    let (windowAway, _) = try #require(app.run(app.routing.request(away)).openedBoard)
    #expect(try app.read(windowAway) == [.window(.noteRecent(away))])
    #expect(try app.read(windowC2) == [.window(.noteRecent(c2))])

    // A quit waits for a copy of A beside the question about D, and while it waits no board and no other copy
    // starts. A copy that fails stops it; one made leaves it to D's question, whose Cancel alone cancels it.
    for (place, stops) in [(c, true), (fixture.url("C3.tack"), false)] {
        let copying = app.routing.copy(windowA, to: place)
        guard case .later(let asked) = app.routing.requestQuit(), let question = asked.question else { preconditionFailure("\(d) is not asked about") }
        #expect(asked == [.ask(question, on: window, after: nil)])
        #expect(app.routing.offersCancelQuit == false)
        #expect(app.routing.cancelQuit() == [])
        #expect(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: windowA)) == [.window(.say(.notOpened(.quitting), on: windowA))])
        #expect(app.run(app.routing.copy(windowA, to: fixture.url("E.tack"))) == [.window(.say(.quitting, on: windowA))])
        let effects = app.run(copying)
        if stops {
            #expect(effects == [.window(.say(.notCopied(.collision(path: c.filePath)), on: windowA)), .withdraw(question), .replyToQuit(false)])
        } else {
            let opened = try #require(effects.openedBoard)
            #expect(effects == [
                .window(.say(.copied(BoardCopied(board: place, revision: Revision(2), flushFailed: nil, stagingLeft: nil)), on: windowA)),
                .window(.openBoard(opened.window, path: place.filePath, watch: opened.watch, screenOf: nil, key: false)),
            ])
            #expect(app.run(app.routing.answer(.cancel, to: question)) == [.replyToQuit(false)])
        }
        app.routing.quitReplied()
        #expect(app.routing.offersCancelQuit == false)
    }

    // Cancel on the question D's close asked stops the quit that came after it, and the copy answers nothing.
    guard case .later(let closing) = app.routing.close(window), let own = closing.question else { preconditionFailure("\(d) is not asked about") }
    let beside = app.routing.copy(windowA, to: fixture.url("C4.tack"))
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.routing.offersCancelQuit == false)
    #expect(app.routing.answer(.cancel, to: own) == [.replyToQuit(false)])
    app.routing.quitReplied()
    #expect(app.run(beside).map { $0 == .replyToQuit(true) || $0 == .replyToQuit(false) } == [false, false])

    // A board that could not be made stops the quit while the copy goes on.
    let gone = fixture.url("gone.png")
    try writeImage(gone.filePath, width: 3, height: 2, shade: 21)
    let making = try #require(app.lookUp(app.routing.pick([.url(gone)], from: windowA)).onlyOpening)
    let meanwhile = app.routing.copy(windowA, to: fixture.url("C5.tack"))
    guard case .later(let quitting) = app.routing.requestQuit(), let about = quitting.question else { preconditionFailure("\(d) is not asked about") }
    try #require(unlink(gone.filePath) == 0)
    #expect(app.run([.open(making)]) == [
        .window(.say(.notOpened(.notMade(.tack(.imageNotFound(path: gone.filePath)))), on: windowA)),
        .withdraw(about), .replyToQuit(false),
    ])
    app.routing.quitReplied()
    #expect(app.run(meanwhile).map { $0 == .replyToQuit(true) || $0 == .replyToQuit(false) } == [false, false])

    // Asked about after D, E says why its copy failed while its close waited. Only the quit waited on E when the
    // next copy failed: cancelled since, it leaves nothing for a later close to say.
    let (windowE, _, _) = try #require(app.run(app.routing.pick([.url(fixture.url("b.png"))], from: nil)).openedDraft)
    let taken = WindowNews.notCopied(.collision(path: c.filePath))
    let failing = app.routing.copy(windowE, to: c)
    guard case .later(let closingD) = app.routing.close(window), let first = closingD.question else { preconditionFailure("\(d) is not asked about") }
    #expect(app.routing.close(windowE) == .later([]))
    #expect(app.run(failing) == [.window(.say(taken, on: windowE))])
    let next = app.routing.answer(.cancel, to: first)
    let second = try #require(next.question)
    #expect(next == [.ask(second, on: windowE, after: taken)])
    #expect(app.routing.answer(.cancel, to: second) == [])
    let failingAgain = app.routing.copy(windowE, to: c)
    guard case .later(let quittingD) = app.routing.requestQuit(), let third = quittingD.question else { preconditionFailure("\(d) is not asked about") }
    #expect(app.run(failingAgain) == [.window(.say(taken, on: windowE))])
    #expect(app.routing.answer(.cancel, to: third) == [.replyToQuit(false)])
    app.routing.quitReplied()
    guard case .later(let closingE) = app.routing.close(windowE), let last = closingE.question else { preconditionFailure("the board of \(windowE) is not asked about") }
    #expect(closingE == [.ask(last, on: windowE, after: nil)])
    #expect(app.run(app.routing.answer(.trash, to: last)) == [.window(.close(windowE))])

    // With no temporary board the quit waits on the copy alone, and is cancelled without a question. Save As is
    // off while it waits.
    let saved = try AppDriver(fixture)
    let (alone, _) = try #require(saved.run(saved.routing.request(a)).openedBoard)
    for (name, cancels) in [("C6.tack", true), ("C7.tack", false)] {
        let copying = saved.routing.copy(alone, to: fixture.url(name))
        #expect(saved.routing.requestQuit() == .later([]))
        #expect(saved.routing.offersCancelQuit == true)
        #expect(saved.routing.menu(key: alone) == MenuEligibility(save: false, saveAs: false, zoom: true))
        if cancels {
            #expect(saved.routing.cancelQuit() == [.replyToQuit(false)])
            saved.routing.quitReplied()
            #expect(saved.routing.menu(key: alone) == MenuEligibility(save: false, saveAs: true, zoom: true))
        }
        #expect(saved.run(copying).contains(.replyToQuit(true)) == !cancels)
    }
    saved.routing.quitReplied()
    #expect(saved.routing.requestQuit() == .now)
}

@Test("A quit asked while a PNG of a board is written waits for it as for a copy: it goes on once the PNG is made, and is answered no when an export failed, whose window says why; the PNG of a share made while a quit waits is offered to nobody, and to the services when the quit was cancelled; no PNG starts once a quit was asked for or while a write runs on the temporary board, and each is of the board where it is then")
func quitWaitsForPicture() throws {
    let fixture = try HeldDraftsFixture()
    #expect(try tack("add", "A.tack", "a.png", in: fixture.folder).status == 0)
    let app = try AppDriver(fixture)
    let (window, d, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
    let (windowA, _) = try #require(app.run(app.routing.request(fixture.url("A.tack"))).openedBoard)

    // While a save moves D no PNG of it starts; then D's window shows no board, and its place's window does.
    let saving = app.routing.save(window, to: fixture.url("S.tack"))
    #expect(app.routing.startsExport(of: window) == false)
    #expect(app.routing.startsExport(of: windowA) == true)
    #expect(app.routing.picture(of: window, for: .export(to: fixture.url("D.png"))) == [.window(.say(.busy(.saving), on: window))])
    guard case .window(.replace(window, let windowS, _, _, _))? = app.run(saving).first else { preconditionFailure("\(d) was not saved") }
    #expect(app.routing.picture(of: window, for: .export(to: fixture.url("D.png"))) == [])
    #expect(app.run(app.routing.picture(of: windowS, for: .export(to: fixture.url("S.png")))) == [])
    #expect(FileManager.default.fileExists(atPath: fixture.folder.path("S.png")))

    // An export fails while the quit waits.
    let taken = fixture.url("S.png")
    let failing = app.routing.picture(of: windowA, for: .export(to: taken))
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.routing.offersCancelQuit == true)
    #expect(app.routing.startsExport(of: windowS) == false)
    let refusal = WindowNews.notExported(reason: "\(taken.filePath) already exists")
    #expect(app.run(failing) == [.window(.say(refusal, on: windowA)), .replyToQuit(false)])
    app.routing.quitReplied()

    // Share… is off on the window until its PNG is made.
    for cancels in [true, false] {
        let folder = ShareFolder()
        defer { folder.remove() }
        let sharing = app.routing.picture(of: windowA, for: .share(folder, fromControls: true))
        #expect(app.routing.startsShare(of: windowA) == false)
        #expect(app.routing.startsExport(of: windowA) == true)
        #expect(app.routing.startsShare(of: windowS) == true)
        #expect(app.routing.requestQuit() == .later([]))
        if cancels {
            #expect(app.routing.cancelQuit() == [.replyToQuit(false)])
            app.routing.quitReplied()
        }
        let picture = folder.url.appending(path: "A.png")
        #expect(app.run(sharing) == (cancels ? [.offer(picture, in: folder, on: windowA, fromControls: true)] : [.replyToQuit(true)]))
        #expect(FileManager.default.fileExists(atPath: picture.filePath))
    }
    app.routing.quitReplied()

    let last = try AppDriver(fixture)
    let (alone, _) = try #require(last.run(last.routing.request(fixture.url("A.tack"))).openedBoard)
    let exporting = last.routing.picture(of: alone, for: .export(to: fixture.url("Last.png")))
    #expect(last.routing.requestQuit() == .later([]))
    #expect(last.run(exporting) == [.replyToQuit(true)])
    #expect(FileManager.default.fileExists(atPath: fixture.folder.path("Last.png")))
}

/// The names of the sheets of the board at `path`, in order.
private func sheetNames(_ path: String) throws -> [String] {
    try BoardFolder.open(at: URL(filePath: path)).read().sheets.map(\.name.rawValue)
}

@Test("Save As… waits while a name is written on the board, and the copy then has that name")
func saveAsWaitsForTheName() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let (window, _, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
    let place = fixture.url("Copy.tack")
    _ = try app.read(window)

    let renaming = try app.rename(in: window, to: "Plan")
    #expect(app.routing.waits(.saveAs, on: window) == true)
    #expect(app.run(renaming).last == .saveAsAgain(window))
    #expect(app.routing.waits(.saveAs, on: window) == false)
    _ = app.run(app.routing.copy(window, to: place))
    #expect(try sheetNames(place.filePath) == ["Plan"])
}

@Test("A temporary board stays where it is while a name is written on it: Save… waits, also with a place chosen for the board, then the board moves with the name on it and leaves nothing behind; a name refused drops the save, says why, and the next Save… goes through")
func saveWaitsForTheName() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let (window, d, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
    let board = fixture.boardURL(d).filePath, place = fixture.url("S.tack")
    #expect(try tack("add", board, "--new-sheet", "Taken", "b.png", in: fixture.folder).status == 0)
    _ = try app.read(window)

    let taken = try #require(SheetName("Taken"))
    let refused = try app.rename(in: window, to: "Taken")
    #expect(app.routing.waits(.save, on: window) == true)
    #expect(app.run(refused).last == .window(.say(.notRenamed(.initial, to: "Taken", .failed(.duplicateSheet(taken, board: board))), on: window)))

    let renaming = try app.rename(in: window, to: "Plan")
    // What was asked for last is what waits: no sheet is made.
    #expect(try app.pressPlus(in: window) == [])
    #expect(app.routing.waits(.save, on: window) == true)
    #expect(app.routing.save(window, to: place) == [])
    #expect(try sheetNames(board) == ["Sheet 1", "Taken"])
    #expect(app.run(renaming).dropFirst() == [.window(.say(.sheetChanged, on: window)), .saveAgain(window)])
    #expect(try sheetNames(board) == ["Plan", "Taken"])

    #expect(app.routing.waits(.save, on: window) == false)
    let saving = app.routing.save(window, to: place)
    #expect(try app.pressPlus(in: window) == [.window(.say(.busy(.saving), on: window))])
    #expect(app.routing.namesSheets(in: window) == false)
    guard case .window(.replace(window, _, place.filePath, _, _))? = app.run(saving).first else {
        Issue.record("the board was not saved once its sheet had its name")
        return
    }
    #expect(try sheetNames(place.filePath) == ["Plan", "Taken"])
    #expect(try listing(fixture.store.root.filePath) == [])
}

@Test("A saved board's window asked to close while a name is written on its board closes once it is written, and the app asked to quit then quits; a name refused stops each once and says why, and the next try goes through")
func closeAndQuitWaitForTheName() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let board = fixture.folder.path("A.tack"), taken = try #require(SheetName("Taken"))
    #expect(try tack("add", "A.tack", "--new-sheet", "Taken", "b.png", in: fixture.folder).status == 0)
    let (window, _) = try #require(app.run(app.routing.request(fixture.url("A.tack"))).openedBoard)
    _ = try app.read(window)
    let refusal = AppEffect.window(.say(.notRenamed(.initial, to: "Taken", .failed(.duplicateSheet(taken, board: board))), on: window))

    let refused = try app.rename(in: window, to: "Taken")
    #expect(app.routing.close(window) == .later([]))
    #expect(app.run(refused).dropFirst() == [refusal])
    let refusedAgain = try app.rename(in: window, to: "Taken")
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.run(refusedAgain).dropFirst() == [refusal, .replyToQuit(false)])
    app.routing.quitReplied()

    let renaming = try app.rename(in: window, to: "Plan")
    #expect(app.routing.close(window) == .later([]))
    #expect(try sheetNames(board) == ["Sheet 1", "Taken"])
    #expect(app.run(renaming).dropFirst() == [.window(.say(.sheetChanged, on: window)), .closeAgain(window)])
    #expect(try sheetNames(board) == ["Plan", "Taken"])
    #expect(app.routing.close(window) == .now)

    _ = try app.read(window)
    let renamingAgain = try app.rename(in: window, to: "Final")
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.run(renamingAgain).dropFirst() == [.window(.say(.sheetChanged, on: window)), .replyToQuit(true)])
    #expect(try sheetNames(board) == ["Final", "Taken"])
}

@Test("What was typed while a name was written is written before a close or a quit that waits goes on, and before the plus makes its sheet; it is dropped with the name before it when that one is refused, which stops the close or the quit", arguments: [true, false])
func closeAndQuitWaitForWhatWasTypedSince(quits: Bool) throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let board = fixture.folder.path("A.tack"), taken = try #require(SheetName("Taken"))
    #expect(try tack("add", "A.tack", "--new-sheet", "Taken", "b.png", in: fixture.folder).status == 0)
    let (window, _) = try #require(app.run(app.routing.request(fixture.url("A.tack"))).openedBoard)
    _ = try app.read(window)
    func end() -> Ending { quits ? app.routing.requestQuit() : app.routing.close(window) }

    let refused = try app.rename(in: window, to: "Taken", then: "Taken 2")
    #expect(refused.rest == [])
    #expect(end() == .later([]))
    #expect(app.run(refused.name).dropFirst() == [
        .window(.say(.notRenamed(.initial, to: "Taken", .failed(.duplicateSheet(taken, board: board))), on: window)),
    ] + (quits ? [.replyToQuit(false)] : []))
    if quits { app.routing.quitReplied() }
    #expect(try sheetNames(board) == ["Sheet 1", "Taken"])

    let plus = try app.rename(in: window, to: "Plan", then: "Plan B")
    #expect(try app.pressPlus(in: window) == [])
    _ = app.run(plus.name)
    // The plus takes the lowest number free once the names are written.
    #expect(try sheetNames(board) == ["Plan B", "Taken", "Sheet 1"])

    _ = try app.read(window)
    let renaming = try app.rename(in: window, to: "Final", then: "Final cut")
    #expect(renaming.rest == [])
    #expect(end() == .later([]))
    #expect(app.run(renaming.name).filter { if case .changed = $0 { false } else { true } } == [
        .window(.say(.sheetChanged, on: window)), .window(.say(.sheetChanged, on: window)),
        quits ? .replyToQuit(true) : .closeAgain(window),
    ])
    #expect(try sheetNames(board) == ["Final cut", "Taken", "Sheet 1"])
}

@Test("A quit that waits for a name to be written is answered no, once, when a question a close asked before it is cancelled, or a move to the Trash asked for before it fails; nothing is asked once the name is written")
func quitWaitingForTheNameIsStopped() throws {
    for isTrashed in [false, true] {
        let fixture = try HeldDraftsFixture()
        let app = try AppDriver(fixture)
        let (temporary, d, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
        let (window, _) = try #require(app.run(app.routing.request(fixture.url("A.tack"))).openedBoard)
        _ = try app.read(window)
        guard case .later(let asking) = app.routing.close(temporary), let question = asking.question else {
            Issue.record("closing a temporary board asked nothing")
            return
        }
        let failure = try TrashObstacle.strayFile.place(before: d, in: app.bin, fixture)
        let trashing = isTrashed ? app.routing.answer(.trash, to: question) : []
        let renaming = try app.rename(in: window, to: "Plan")
        #expect(app.routing.requestQuit() == .later([]))

        let stopped = isTrashed ? app.run(trashing) : app.run(app.routing.answer(.cancel, to: question))
        #expect(stopped == (isTrashed ? [.window(.say(.notTrashed(failure), on: temporary)), .replyToQuit(false)] : [.replyToQuit(false)]))
        if stopped.contains(.replyToQuit(false)) { app.routing.quitReplied() }
        #expect(app.run(renaming).dropFirst() == [.window(.say(.sheetChanged, on: window))])
        #expect(try sheetNames(fixture.folder.path("A.tack")) == ["Plan"])
    }
}

@Test("Images dropped on a temporary board go to the sheet shown when they landed, and Share… and Export… draw the one shown when they were asked for, whichever sheet the window shows by the time the work runs; a PNG is named for its sheet when the board has several, within the length a file name can have")
func dropsAndPicturesGoToTheSheetShownThen() throws {
    let fixture = try HeldDraftsFixture()
    try writeImage(fixture.folder.path("wide.png"), width: 200, height: 100)
    try writeImage(fixture.folder.path("square.png"), width: 100, height: 100)
    let app = try AppDriver(fixture)
    let (window, d, _) = try #require(app.run(app.routing.pick([.url(fixture.url("wide.png"))], from: nil)).openedDraft)
    let board = fixture.boardURL(d).filePath
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(board)))
    #expect(status.picturedSheet == PicturedSheet(id: .initial, name: nil, folderID: try folderID(of: board)))

    let long = String(repeating: "x", count: 300)
    for name in ["Step 2", long] {
        #expect(try tack("add", board, "--new-sheet", name, "square.png", in: fixture.folder).status == 0)
    }
    _ = status.apply(.success(try readSnapshot(board)))
    let ids = status.tabs.map(\.id)

    // Bounds 100 x 148 for the square image under its label band, so 2000 x 2960; the first sheet's are 200 x 148.
    for (id, name) in [(ids[1], "Untitled Step 2.png"), (ids[2], "Untitled \(String(repeating: "x", count: 242)).png")] {
        _ = status.select(id, leaving: nil)
        let asked = try #require(status.picturedSheet)
        _ = status.select(ids[0], leaving: nil)
        let folder = ShareFolder()
        defer { folder.remove() }
        let place = folder.url.appending(path: name)
        #expect(app.run(app.routing.picture(of: window, showing: asked, for: .share(folder, fromControls: false)))
            == [.offer(place, in: folder, on: window, fromControls: false)])
        #expect(try pixelSize(of: place) == [2000, 2960])
        let export = fixture.url("\(id).png")
        #expect(app.run(app.routing.picture(of: window, showing: asked, for: .export(to: export))) == [])
        #expect(try pixelSize(of: export) == [2000, 2960])
    }

    #expect(app.run(app.routing.drop([.url(fixture.url("b.png"))], on: window, showing: ids[1])) == [.window(.say(.added([]), on: window))])
    #expect(try readSnapshot(board).board.sheets.map(\.rounds.count) == [1, 2, 1])
    // A window that has not read its board yet is to show its first sheet.
    #expect(app.run(app.routing.drop([.url(fixture.url("b.png"))], on: window, showing: nil)) == [.window(.say(.added([]), on: window))])
    #expect(try readSnapshot(board).board.sheets.map(\.rounds.count) == [2, 2, 1])
}

@Test("Images dropped on a saved board go to the sheet its window showed then, in the order given and as one round, whichever sheet it shows once they are looked up; one that is refused leaves the board as it was, and they are not offered to be added again")
func imagesGoToTheSheetOfASavedBoardShownThen() throws {
    let fixture = try HeldDraftsFixture()
    let folder = fixture.folder
    try #require(try tack("add", "A.tack", "--new-sheet", "X", "c.png", in: folder).status == 0)
    let app = try AppDriver(fixture)
    let a = fixture.url("A.tack")
    let (window, _) = try #require(app.run(app.routing.request(a)).openedBoard)
    _ = try app.read(window)
    let shown = try folderID(of: a.filePath)
    let (y, x) = try (SheetID.initial, #require(readSnapshot(a.filePath).board.sheets.last).id)

    // Dropped with X shown and looked up once the window shows Y, where nothing more is dropped.
    let held = app.routing.drop([.url(fixture.url("b.png")), .url(fixture.url("a.png"))], on: window, showing: x, in: shown)
    let effects = app.run(held)
    let board = try readSnapshot(a.filePath).board
    #expect(board.revision == Revision(2) && board.sheets.map(\.rounds.count) == [0, 2])
    let round = try #require(board.sheets[1].rounds.last)
    #expect(try round.columns.value == 2 && round.panels.map { try fileBytes("\(a.filePath)/\($0.image.path)") }
        == ["b.png", "a.png"].map { try fileBytes(folder.path($0)) })
    let pieces = try #require(SheetPieces(round: round.id, on: board))
    #expect(effects == [.added(.added(pieces, [], failure: nil), in: shown, on: window), .window(.say(.added([]), on: window))])

    try Data(fileBytes(folder.path("a.png")).dropLast(20)).write(to: fixture.url("cut.png"))
    let before = try fileBytes("\(a.filePath)/board.json")
    let refusal = RoundRefusal.failed(.imageTruncated(path: folder.path("cut.png")))
    #expect(app.run(app.routing.drop([.url(fixture.url("a.png")), .url(fixture.url("cut.png"))], on: window, showing: y, in: shown))
        == [.added(.refused(refusal), in: shown, on: window), .window(.say(.notPut(refusal), on: window))])
    #expect(WindowNews.notPut(refusal).message
        == "Couldn’t add the images. \(folder.path("cut.png")) is cut short: it does not end with its format's end marker. No round was added.")
    #expect(WindowNews.notPut(refusal).offers == [] && app.routing.addAgain(on: window) == [])
    #expect(try fileBytes("\(a.filePath)/board.json") == before && listing("\(a.filePath)/images").count == 3)
}

@Test("Paste takes the files copied, in order and never the picture that comes with them, or else one image, as PNG before TIFF before any other, and nothing of text and addresses alone or of a clipboard that changes while it is read. It is the board's only with the keyboard on the board itself, nothing over it and no press under way")
func pasteTakesFilesOrOneImage() throws {
    let url = OfferedItem.url(URL(filePath: "/work/a.png")), other = OfferedItem.url(URL(filePath: "/work/b.png"))
    /// Reads a clipboard of `types` that changed `changes` times by each look at that, and tells which bytes were asked for.
    func read(_ types: [String], changes: [Int] = [4, 4], bytes: Data? = Data("image".utf8)) -> (Result<Clipping?, PasteRefusal>, asked: [String]) {
        var asked: [String] = [], left = changes
        let reader = ClipboardReader(changeCount: { left.removeFirst() }, types: { types }, files: { [url, other] }, bytes: {
            asked.append($0)
            return bytes
        })
        let isOffered = reader.hasOffer
        let result = Result { () throws(PasteRefusal) in try reader.read() }
        if case .success(let clipping) = result { #expect(isOffered == (clipping != nil), "\(types)") }
        return (result, asked)
    }

    let finder = ["public.file-url", "public.utf8-plain-text", "public.png", "public.tiff", "public.file-url"]
    #expect(read(finder) == (.success(.files([url, other])), []))
    #expect(read(["public.png", "public.url", "public.file-url"]) == (.success(.files([url, other])), []))
    let image = Clipping.image(Data("image".utf8))
    #expect(read(["public.html", "public.url", "public.tiff", "public.png"]) == (.success(image), ["public.png"]))
    #expect(read(["public.jpeg", "public.utf8-plain-text", "public.tiff"]) == (.success(image), ["public.tiff"]))
    #expect(read(["public.url", "com.compuserve.gif", "public.jpeg"]) == (.success(image), ["com.compuserve.gif"]))
    for nothing in [[], ["public.utf8-plain-text", "public.rtf"], ["public.url", "public.html"], ["com.adobe.pdf"], ["com.apple.pasteboard.promised-file-url"]] {
        #expect(read(nothing) == (.success(nil), []), "\(nothing)")
    }
    #expect(read(["public.tiff"], changes: [4, 5]).0 == .failure(.clipboardChanged))
    #expect(read(finder, changes: [4, 5]).0 == .failure(.clipboardChanged))
    #expect(read(["public.tiff"], bytes: nil).0 == .failure(.noBytes))

    func paste(_ holder: BoardFocus.Holder, isCovered: Bool = false, on selection: BoardSelection = BoardSelection()) -> BoardAction? {
        BoardFocus(holder: holder, isCovered: isCovered, isRowOpen: false).action(for: .paste, on: selection)
    }
    #expect(paste(.canvas) == .paste)
    #expect([.text, .other, .chip(.generate())].map { paste($0) } == [nil, nil, nil])
    #expect(paste(.canvas, isCovered: true) == nil)
}

@Test("Images dropped on a window are not given up for others dropped there before they were looked up: a saved board gets them and says of the others that it is still adding, and from the blank board each drop starts a board of its own")
func laterDropLeavesTheOneBefore() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let board = fixture.url("A.tack")
    let (window, _) = try #require(app.run(app.routing.request(board)).openedBoard)
    _ = try app.read(window)
    let folder = try folderID(of: board.filePath)
    func drop(_ name: String, on window: WindowID) -> [AppEffect] {
        app.routing.drop([.url(fixture.url(name))], on: window, showing: .initial, in: folder)
    }
    let (first, second) = (drop("a.png", on: window), drop("b.png", on: window))
    let adding = app.lookUp(first)
    #expect(app.lookUp(second) == [.window(.say(.busy(.adding), on: window))])
    _ = app.run(adding)
    let saved = try readSnapshot(board.filePath).board
    let images = try saved.rounds.flatMap(\.panels).map { try fileBytes("\(board.filePath)/\($0.image.path)") }
    #expect(images == [try fileBytes(fixture.folder.path("a.png"))])

    let blankBoard = try #require(app.run(app.routing.newBoard(minimized: [])).shownBlankBoard)
    let (third, fourth) = (drop("a.png", on: blankBoard), drop("b.png", on: blankBoard))
    let drafts = try [third, fourth].map { try #require(app.run($0).openedDraft).draft }
    let started = try drafts.map { draft in
        let path = fixture.boardURL(draft).filePath
        return try readSnapshot(path).board.rounds.flatMap(\.panels).map { try fileBytes("\(path)/\($0.image.path)") }
    }
    #expect(started == [[try fileBytes(fixture.folder.path("a.png"))], [try fileBytes(fixture.folder.path("b.png"))]])
}

@Test("Images dropped on a saved board while a name is being written there are added after it, and a close waits for them; others dropped before that are not taken. A quit waits for images being added, takes none after it was asked for, and is answered no when they are refused")
func imagesOnASavedBoardAreNotLost() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let a = fixture.url("A.tack")
    let (window, _) = try #require(app.run(app.routing.request(a)).openedBoard)
    _ = try app.read(window)
    let shown = try folderID(of: a.filePath)
    func drop(_ name: String) -> [AppEffect] {
        app.lookUp(app.routing.drop([.url(fixture.url(name))], on: window, showing: .initial, in: shown))
    }
    func images() throws -> [Data] {
        try readSnapshot(a.filePath).board.rounds.flatMap(\.panels).map { try fileBytes("\(a.filePath)/\($0.image.path)") }
    }
    func bytes(_ names: String...) throws -> [Data] { try names.map { try fileBytes(fixture.folder.path($0)) } }

    func edits() -> [Bool] { [app.routing.editsBoard(in: window), app.routing.namesSheets(in: window)] }

    let naming = try app.rename(in: window, to: "Front")
    #expect(edits() == [true, false])
    #expect(drop("a.png") == [])
    #expect(edits() == [false, false])
    #expect(drop("b.png") == [.window(.say(.busy(.adding), on: window))])
    #expect(app.routing.close(window) == .later([]))
    let done = app.run(naming)
    #expect(done.last == .closeAgain(window) && done.filter { $0 == .closeAgain(window) }.count == 1)
    #expect(try sheetNames(a.filePath) == ["Front"] && images() == bytes("a.png"))
    #expect(edits() == [true, true])

    let adding = drop("b.png")
    #expect(drop("c.png") == [.window(.say(.busy(.adding), on: window))])
    #expect(app.routing.requestQuit() == .later([]))
    #expect(drop("c.png") == [.window(.say(.notPut(.quitting), on: window))])
    #expect(WindowNews.notPut(.quitting).message == "Couldn’t add the images. Tack is about to quit. No round was added.")
    #expect(app.run(adding).last == .replyToQuit(true))
    #expect(try images() == bytes("a.png", "b.png"))

    let next = try AppDriver(fixture)
    let (other, _) = try #require(next.run(next.routing.request(a)).openedBoard)
    try Data("text".utf8).write(to: fixture.url("notes.png"))
    let refused = next.lookUp(next.routing.drop([.url(fixture.url("notes.png"))], on: other, showing: .initial, in: shown))
    #expect(next.routing.requestQuit() == .later([]))
    #expect(next.run(refused).last == .replyToQuit(false))
    #expect(try images() == bytes("a.png", "b.png"))
}

@Test("An image pasted on a saved board is one round, with no label, of the sheet shown then. Until it is on the board a close waits and nothing else is pasted, dropped or edited in the window; then no file of it is left outside the board. One that is refused leaves the board as it was, and the window says why")
func imagePastedOnASavedBoard() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let a = fixture.url("A.tack")
    let (window, _) = try #require(app.run(app.routing.request(a)).openedBoard)
    _ = try app.read(window)
    let shown = try folderID(of: a.filePath)
    let pixels: [[UInt8]] = [[200, 40, 20, 255], [0, 0, 0, 0]]
    func paste(_ pixels: [[UInt8]]) throws -> [AppEffect] {
        let copied = Clipping.image(try encoded([image(pixels, width: pixels.count)], as: .tiff))
        return app.routing.paste(copied, on: window, showing: .initial, in: shown)
    }
    func starts() -> [Bool] { [app.routing.startsPaste(on: window), app.routing.editsBoard(in: window)] }

    #expect(starts() == [true, true])
    let pasting = try paste(pixels)
    #expect(pasting.count == 1 && starts() == [false, false])
    #expect(try paste(pixels) == [])
    #expect(app.lookUp(app.routing.drop([.url(fixture.url("b.png"))], on: window, showing: .initial, in: shown))
        == [.window(.say(.busy(.adding), on: window))])
    #expect(app.routing.close(window) == .later([]))
    let done = app.run(pasting)
    let board = try readSnapshot(a.filePath).board
    #expect(board.revision == Revision(1) && board.rounds.map { $0.panels.map(\.label) } == [[nil]])
    let round = try #require(board.rounds.first), pieces = try #require(SheetPieces(round: round.id, on: board))
    #expect(try decoded(fileBytes("\(a.filePath)/\(round.panels[0].image.path)")).pixels == pixels)
    #expect(done == [.added(.added(pieces, [], failure: nil), in: shown, on: window), .window(.say(.added([]), on: window)), .closeAgain(window)])
    #expect(app.pastedFilesStay == [false])
    #expect(starts() == [true, true])

    let refusal = PasteRefusal.image(.tooLarge(width: 16385, height: 1))
    #expect(app.run(try paste([[UInt8]](repeating: pixels[0], count: 16385))) == [.window(.say(.notPasted(refusal), on: window))])
    #expect(WindowNews.notPasted(refusal).message == "Couldn’t paste. The image is 16385x1 px; each side must be at most 16384 px.")
    #expect(try readSnapshot(a.filePath).board == board)
    #expect(app.pastedFiles.count == 1 && starts() == [true, true])
}

@Test("Nothing on a board is put elsewhere while anything else asked for in its window is at work: a name being written, images being looked up or added, or a copy, of a saved and of a temporary board. A PNG being written, and work in another window, do not stop it")
func boardIsArrangedOnlyAtRest() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let (saved, _) = try #require(app.run(app.routing.request(fixture.url("A.tack"))).openedBoard)
    let (temporary, _, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
    for window in [saved, temporary] { _ = try app.read(window) }
    let both = [saved, temporary]
    /// Which of the two arrange their board while `effects` are to be done, and once they are.
    func arranges(_ effects: [AppEffect]) -> [[Bool]] {
        let meanwhile = both.map { app.routing.arrangesBoard(in: $0) }
        _ = app.run(effects)
        return [meanwhile, both.map { app.routing.arrangesBoard(in: $0) }]
    }
    let (first, second) = ([[false, true], [true, true]], [[true, false], [true, true]])
    #expect(arranges([]) == [[true, true], [true, true]])
    #expect(arranges(try app.rename(in: saved, to: "Front")) == first)
    #expect(arranges(try app.rename(in: temporary, to: "Front")) == second)
    let dropped = [OfferedItem.url(fixture.url("b.png"))]
    #expect(arranges(app.routing.drop(dropped, on: temporary, showing: .initial, in: nil)) == second)
    #expect(arranges(app.lookUp(app.routing.drop(dropped, on: temporary, showing: .initial, in: nil))) == second)
    #expect(arranges(app.routing.copy(saved, to: fixture.url("C.tack"))) == first)
    #expect(arranges(app.routing.copy(temporary, to: fixture.url("D.tack"))) == second)
    #expect(arranges(app.routing.picture(of: saved, for: .export(to: fixture.url("A.png")))) == [[true, true], [true, true]])
}

@Test("A quit asked for while an image pasted on the blank board is made ready waits, and asks about the temporary board made of it. While one is made ready for a temporary board, images that could not be added there before are not added again")
func quitWaitsForAnImagePasted() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    let copied = Clipping.image(try encoded([image([[200, 40, 20, 255]], width: 1)], as: .png))
    let pasting = app.routing.paste(copied, on: blankBoard, showing: nil, in: nil)
    #expect(app.routing.requestQuit() == .later([]))
    let done = app.run(pasting)
    let (window, draft, _) = try #require(done.openedDraft)
    guard case .ask(let question, on: window, after: nil)? = done.last else { preconditionFailure("\(done) asks nothing about \(window)") }
    #expect(try fixture.board(draft).rounds.map(\.panels.count) == [1])
    #expect(app.run(app.routing.answer(.cancel, to: question)) == [.replyToQuit(false)])
    app.routing.quitReplied()

    try Data("text".utf8).write(to: fixture.url("late.png"))
    let failure = DraftStoreError.tack(.notAnImage(path: fixture.folder.path("late.png")))
    #expect(app.run(app.routing.drop([.url(fixture.url("late.png"))], on: window, showing: .initial))
        == [.window(.say(.notAdded(failure, .notCommitted), on: window))])
    try writeImage(fixture.folder.path("late.png"), width: 3, height: 2, shade: 9)
    let next = app.routing.paste(copied, on: window, showing: .initial, in: nil)
    #expect(app.routing.addAgain(on: window) == [.window(.say(.busy(.adding), on: window))])
    _ = app.run(next)
    #expect(try fixture.board(draft).rounds.map(\.panels.count) == [1, 1])
}

extension AppRouting {
    /// A PNG of a board with one sheet.
    fileprivate mutating func picture(of window: WindowID, for use: BoardPicture.Use) -> [AppEffect] {
        // A window with no board makes no PNG, whichever folder is named.
        let folder = try! folderID(of: board(in: window)?.filePath ?? "/")
        return picture(of: window, showing: PicturedSheet(id: .initial, name: nil, folderID: folder), for: use)
    }
}

/// The folder at `path`.
private func folderID(of path: String) throws -> FileID {
    var info = stat()
    try #require(stat(path, &info) == 0)
    return FileID(info)
}

/// The width and height of the PNG at `url`, in pixels.
private func pixelSize(of url: URL) throws -> [Int] {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    return [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].compactMap { properties[$0] as? Int }
}

@Test("A PNG's name is its board's, then its sheet's when the board has several, with no character a file name cannot have, and at most 255 bytes long", arguments: [
    ("Work.tack", nil, "Work.png"),
    ("Work.tack", "Step 2", "Work Step 2.png"),
    ("Work.tack", "Before/after: 1", "Work Before-after- 1.png"),
    ("9:41.tack", nil, "9-41.png"),
    // An accent joins the sign before it into one character, which still holds the sign.
    ("9:\u{301}41.tack", "A/\u{301}B", "9-\u{301}41 A-\u{301}B.png"),
    // "Work " and ".png" are 9 bytes, and each é is 2.
    ("Work.tack", String(repeating: "\u{E9}", count: 200), "Work \(String(repeating: "\u{E9}", count: 123)).png"),
])
func pictureNames(board: String, sheet: String?, expected: String) throws {
    let pictured = PicturedSheet(id: .initial, name: try sheet.map { try #require(SheetName($0)) }, folderID: try folderID(of: "/"))
    #expect(BoardPicture.name(of: pictured, on: URL(filePath: "/Boards/\(board)")) == expected)
}

@Test("A PNG that could not be made is said in the words of what was asked, Share… or Export…, on the window it was asked from, or in a window of its own while a save of the temporary board is about to replace that one")
func saysWhyNoPicture() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let (window, _, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
    let taken = fixture.url("b.png")

    let folder = ShareFolder()
    try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: false)
    let share = app.run(app.routing.picture(of: window, for: .share(folder, fromControls: true)))
    guard share.count == 1, case .window(.say(let news, on: window)) = share[0] else {
        Issue.record("\(share) says nothing of the share on its window")
        return
    }
    #expect(news.message == "Couldn’t share the board. create \(folder.url.filePath): File exists.")

    let export = app.run(app.routing.picture(of: window, for: .export(to: taken)))
    #expect(export == [.window(.say(.notExported(reason: "\(taken.filePath) already exists"), on: window))])

    let replacement = try #require(PNGReplacement(at: taken))
    let confirmed = app.routing.picture(of: window, for: .export(to: taken, replacing: replacement))
    #expect(app.run(confirmed) == [])

    // Another board stands at the board's path by the time the PNG is made: nothing of it is in one.
    let place = app.routing.board(in: window)
    let board = try #require(place), aside = fixture.url("aside.tack")
    let asked = PicturedSheet(id: .initial, name: nil, folderID: try folderID(of: board.filePath))
    try FileManager.default.moveItem(at: board, to: aside)
    try FileManager.default.copyItem(at: aside, to: board)
    let other = fixture.url("other.png")
    #expect(app.run(app.routing.picture(of: window, showing: asked, for: .export(to: other)))
        == [.window(.say(.notExported(reason: "no board at \(board.filePath)"), on: window))])
    #expect(!FileManager.default.fileExists(atPath: other.filePath))
    try FileManager.default.removeItem(at: board)
    try FileManager.default.moveItem(at: aside, to: board)

    // Saved while the PNG is written, which ends first.
    let exporting = app.routing.picture(of: window, for: .export(to: taken))
    let both = app.run(exporting + app.routing.save(window, to: fixture.url("S.tack")))
    guard both.count == 2, case .window(.showProblem(_, let message)) = both[0], case .window(.replace(window, _, _, _, _)) = both[1] else {
        Issue.record("\(both) loses why no PNG was made")
        return
    }
    #expect(message == "Couldn’t export the board. \(taken.filePath) already exists.")
}

@Test("T3, T4, T5: a saved temporary board's window gives way to one of the saved board, in its place and with the keyboard when it had it; what a URL event, a drop or a pick asks for while the board moves is looked up once it has, so the path it goes to has one window; nothing of the temporary board counts from then on; a saved board that cannot be read says why, offers to reveal it and to read it again, at its path now, and goes into recents once it shows; a board saved as its window closes opens no window; the board is moved once")
func moveQueuesOpenAndRetriesOnlyDestination() throws {
    let fixture = try HeldDraftsFixture()
    let a = fixture.url("A.tack")
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    let (window, d, watch) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: blankBoard)).openedDraft)
    #expect(try app.read(window) == [.window(.close(blankBoard))])
    let lastReading = try readings(of: fixture.boardURL(d).filePath)[0]
    let folderD = try lastReading.get().folderID
    let s = fixture.url("S.tack")

    // Asked for before the save: A's outcome comes while the board moves, and D's and the drop's after it.
    let early = app.routing.request(a)
    let lateURL = try #require(app.routing.request(fixture.boardURL(d)).lookedUp(app.routing.drafts))
    let lateDrop = try #require(app.routing.drop([.url(fixture.url("c.png"))], on: window).lookedUp(app.routing.drafts))
    #expect(lateURL.resolution.intent == .reuse(d))

    let saving = app.routing.save(window, to: s)
    guard saving.count == 1, case .write(let move) = saving[0] else { preconditionFailure("\(saving) is no save") }
    #expect(app.lookUp(early) == [])
    #expect(app.routing.request(s) == [])
    #expect(app.routing.pick([.url(fixture.url("b.png"))], from: nil) == [])
    let moved = move.perform(movingToTrash: noTrash)
    #expect(app.routing.request(s) == [])

    // The held requests are looked up once the board has moved, in the order they were made.
    let handoff = app.routing.completed(moved, key: window)
    guard case .window(.replace(window, let windowS, s.filePath, let watchS, key: true)) = handoff.first else {
        Issue.record("\(handoff) does not put the saved board in the temporary board's place")
        return
    }
    #expect(app.routing.windows == [windowS])
    #expect(app.routing.drafts.held == [])
    #expect(app.routing.draftRouting.retired == [d: .saved(board: s)])
    #expect(app.routing.draftRouting.watch(of: d) == nil)
    let after = app.run(handoff)
    let (windowA, watchA) = try #require(after.openedBoard)
    let (windowE, e, watchE) = try #require(after.openedDraft)
    let shown = after.compactMap { effect -> WatchGeneration? in
        guard case .window(.watchAgain(windowS, let watch)) = effect else { return nil }
        return watch
    }
    try #require(shown.count == 2)
    #expect(after == [
        handoff[0],
        .window(.openBoard(windowA, path: a.filePath, watch: watchA, screenOf: nil, key: false)),
        .window(.watchAgain(windowS, shown[0])), .window(.orderFront(windowS, key: false)),
        .window(.watchAgain(windowS, shown[1])), .window(.orderFront(windowS, key: false)),
        .window(.openDraft(windowE, e, path: fixture.boardURL(e).filePath, watch: watchE, screenOf: nil, key: true)),
    ])

    // What was looked up before the save leads to the saved board too, and images dropped on the
    // temporary board before its window showed a sheet are refused on the saved board's window.
    let again = app.run(app.routing.resolved(lateURL.request, lateURL.resolution, active: true))
    #expect(again.watchedAgain(windowS, key: false) != nil)
    #expect(app.run(app.routing.resolved(lateDrop.request, lateDrop.resolution, active: true)) == [.window(.refuse(.noSheetShown, on: windowS))])

    // One window shows S, and nothing of D counts.
    #expect(try app.read(windowS) == [.window(.noteRecent(s))])
    #expect(app.routing.read(lastReading, by: watch, in: window, status: BoardStatus()) == [])
    #expect(app.routing.read(lastReading, by: watchS, in: windowS, status: BoardStatus()) == [])
    #expect(app.routing.closed(window) == [])
    #expect(app.routing.completed(moved, key: windowS) == [])
    #expect(app.routing.save(window, to: fixture.url("S2.tack")) == [])
    #expect(app.routing.save(windowS, to: fixture.url("S2.tack")) == [])
    #expect(app.routing.readAgain(window) == [])
    #expect(app.routing.windows == [windowS, windowA, windowE])
    #expect(try readings(of: s.filePath)[0].get().folderID == folderD)
    #expect(try fixture.store.recoverableDrafts() == [FoundDraft(name: e.rawValue, state: .inUse)])

    // E's folder holds an entry that is not Tack's, and its board cannot be read where it went.
    let folderE = try readings(of: fixture.boardURL(e).filePath)[0].get().folderID
    try Data("kept".utf8).write(to: fixture.draftFolder(e).appending(path: ".DS_Store"))
    let s2 = fixture.url("S2.tack")
    let receipt = DraftSaved(board: s2, folderLeft: .unknownEntries([".DS_Store"]))
    let left = app.run(app.routing.save(windowE, to: s2))
    guard case .window(.replace(windowE, let windowS2, s2.filePath, let watchS2, key: false)) = left.first else {
        Issue.record("\(left) does not put the saved board in the temporary board's place")
        return
    }
    #expect(left == [
        .window(.replace(windowE, with: windowS2, path: s2.filePath, watch: watchS2, key: false)),
        .window(.say(.saved(receipt), on: windowS2)),
    ])
    #expect(WindowNews.saved(receipt).message
        == "Board saved at \(s2.filePath). Its temporary folder stays: it holds entries Tack did not make: .DS_Store.")
    let manifest = s2.appending(path: "board.json").filePath
    try #require(chmod(manifest, 0) == 0)
    let denied = TackError.io(operation: "open", path: manifest, errno: EACCES)
    #expect(throws: denied) { try BoardFolder.open(at: s2).read() }
    let unread = WindowNews.notReopened(receipt, denied)
    #expect(try app.read(windowS2) == [.window(.say(unread, on: windowS2))])
    #expect(unread.message == "Board saved at \(s2.filePath) but couldn’t reopen it. \(denied.message).")
    #expect(unread.offers == [.reveal(s2), .retry])
    #expect(NewsOffer.reveal(s2).title == "Reveal in Finder" && NewsOffer.retry.title == "Retry")
    let retried = app.run(app.routing.readAgain(windowS2))
    guard retried.count == 1, case .window(.watchAgain(windowS2, let watchAgain)) = retried[0] else {
        Issue.record("\(retried) does not read the saved board again")
        return
    }
    #expect(watchAgain != watchS2)
    #expect(try app.read(windowS2) == [.window(.say(unread, on: windowS2))])
    try #require(chmod(manifest, 0o644) == 0)
    #expect(app.run(app.routing.readAgain(windowS2)).count == 1)
    #expect(try app.read(windowS2) == [.window(.say(.saved(receipt), on: windowS2)), .window(.noteRecent(s2))])
    #expect(try app.read(windowS2) == [])
    #expect(app.routing.windows == [windowS, windowA, windowS2])
    #expect(try readings(of: s2.filePath)[0].get().folderID == folderE)
    #expect(try listing(fixture.draftFolder(e).filePath) == [".DS_Store", "draft.json"])

    // S moved away since, the window that showed it closes for a board saved at that path, whose own window
    // gives its place and its frame. S is a board of its own where it is now.
    let (windowF, f, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
    let elsewhere = fixture.url("Elsewhere.tack")
    try #require(rename(s.filePath, elsewhere.filePath) == 0)
    let there = app.run(app.routing.save(windowF, to: s))
    guard case .window(.replace(windowF, let windowThere, s.filePath, let watchThere, key: false)) = there.last else {
        Issue.record("\(there) does not put the saved board in the temporary board's place")
        return
    }
    // The system keeps a window's frame under its board's path, for one window at a time.
    #expect(there == [
        .window(.close(windowS)),
        .window(.replace(windowF, with: windowThere, path: s.filePath, watch: watchThere, key: false)),
    ])
    #expect(app.routing.draftRouting.retired[f] == .saved(board: s))
    let (windowElsewhere, _) = try #require(app.run(app.routing.request(elsewhere)).openedBoard)
    #expect(try app.read(windowElsewhere) == [.window(.noteRecent(elsewhere))])
    #expect(try app.read(windowThere) == [.window(.noteRecent(s))])
    #expect(app.routing.windows == [windowA, windowS2, windowThere, windowElsewhere])

    // Saved as its window closes, after a save that failed, G opens no window; what its folder keeps is said.
    let (windowG, g, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
    try Data("kept".utf8).write(to: fixture.draftFolder(g).appending(path: ".DS_Store"))
    // What was held while a save ran is looked up once it failed too.
    let parent = fixture.folder.path("None")
    try #require(mkdir(parent, 0o755) == 0)
    let nowhere = fixture.url("None/G.tack")
    let choice = try ConfirmedDestination.confirming(nowhere)
    let failing = app.routing.save(windowG, to: choice)
    #expect(app.routing.request(a) == [])
    try #require(rmdir(parent) == 0)
    let failed = app.run(failing)
    #expect(failed.first == .window(.say(.notSaved(.failed(.tack(.io(operation: "open", path: fixture.folder.path("None"), errno: ENOENT)))), on: windowG)))
    #expect(Array(failed.dropFirst()).watchedAgain(windowA, key: false) != nil)
    guard case .later(let asked) = app.routing.close(windowG), let question = asked.question else { preconditionFailure("\(g) is not asked about") }
    #expect(asked == [.ask(question, on: windowG, after: nil)])
    let collision = WindowNews.notSaved(.collision(path: a.filePath))
    let refused = app.run(app.routing.answer(.save(to: a), to: question))
    let second = try #require(refused.question)
    #expect(refused == [.window(.say(collision, on: windowG)), .ask(second, on: windowG, after: collision)])
    let s3 = fixture.url("S3.tack")
    let closed = app.run(app.routing.answer(.save(to: s3), to: second))
    let kept = WindowNews.saved(DraftSaved(board: s3, folderLeft: .unknownEntries([".DS_Store"])))
    let words = try #require(kept.message)
    let problem = try #require(Array(closed.dropLast()).problem(saying: words))
    #expect(closed.last == .window(.close(windowG)))
    #expect(app.routing.windows == [windowA, windowS2, windowThere, windowElsewhere, problem])
    #expect(app.routing.close(windowThere) == .now)
    #expect(try BoardFolder.open(at: s3).read().revision == Revision(1))

    // A close answered Move to Trash closes the window only once the board is in the Trash: what kept it
    // out is said on the window, which can be closed again.
    let notTrashed = [
        "Couldn’t move the board to the Trash. Directory not empty.",
        "Couldn’t move the board to the Trash. %@ is not a temporary board Tack can use: it holds entries its record does not name: .DS_Store.",
    ]
    for (obstacle, words) in zip(TrashObstacle.allCases, notTrashed) {
        let (windowH, h, _) = try #require(app.run(app.routing.pick([.url(fixture.url("a.png"))], from: nil)).openedDraft)
        let failure = try obstacle.place(before: h, in: app.bin, fixture)
        guard case .later(let first) = app.routing.close(windowH), let refusing = first.question else { preconditionFailure("\(h) is not asked about") }
        #expect(app.run(app.routing.answer(.trash, to: refusing)) == [.window(.say(.notTrashed(failure), on: windowH))])
        #expect(WindowNews.notTrashed(failure).message == words.replacingOccurrences(of: "%@", with: fixture.draftFolder(h).filePath))
        #expect(app.routing.windows.contains(windowH))
        try obstacle.clear(from: h, in: app.bin, fixture)
        guard case .later(let second) = app.routing.close(windowH), let allowing = second.question else { preconditionFailure("\(h) is not asked about") }
        #expect(app.run(app.routing.answer(.trash, to: allowing)) == [.window(.close(windowH))])
        #expect(app.bin.moved.last == fixture.draftFolder(h).filePath)
    }

    // Asked for twice, a board saved since the first answer is looked up where it is for the second, and the
    // quit that waited on that one goes ahead.
    let twice = fixture.boardURL(try fixture.leave("b.png"))
    let firstOpening = try #require(app.lookUp(app.routing.request(twice)).onlyOpening)
    let secondOpening = try #require(app.lookUp(app.routing.request(twice)).onlyOpening)
    let (windowI, _, _) = try #require(app.run([.open(firstOpening)]).openedDraft)
    _ = app.run(app.routing.save(windowI, to: fixture.url("S4.tack")))
    let windowS4 = try #require(app.routing.windows.last)
    #expect(app.routing.requestQuit() == .later([]))
    let goesAhead = app.run([.open(secondOpening)])
    #expect(goesAhead.first == .replyToQuit(true))
    #expect(Array(goesAhead.dropFirst()).watchedAgain(windowS4, key: false) != nil)

    // A board is moved aside and a temporary one saved over its path. An image picked meanwhile in the window
    // of the board moved aside makes its board, whatever the temporary board's window answered before. What was
    // looked up before the save and comes after it is looked up again, so the board moved aside has a window
    // of its own.
    let aside = try HeldDraftsFixture()
    let other = try AppDriver(aside)
    let (path, away) = (aside.url("A.tack"), aside.url("Away.tack"))
    let windowAside = try #require(other.run(other.routing.request(path)).openedBoard).window
    #expect(try other.read(windowAside) == [.window(.noteRecent(path))])
    let windowJ = try #require(other.run(other.routing.pick([.url(aside.url("a.png"))], from: nil)).openedDraft).window
    #expect(other.run(other.routing.pick([.notAFile], from: windowJ)) == [.window(.refuse(.filesOnly, on: windowJ))])
    let before = other.routing.request(path)
    let answer = try #require(before.lookedUp(other.routing.drafts))
    try #require(rename(path.filePath, away.filePath) == 0)
    let save = other.routing.save(windowJ, to: path)
    #expect(other.routing.pick([.url(aside.url("b.png"))], from: windowAside) == [])
    let ended = other.run(save)
    #expect(ended.openedDraft != nil)
    guard case .window(.close(windowAside)) = ended.first, case .window(.replace(windowJ, let over, path.filePath, _, key: false)) = ended.dropFirst().first else {
        preconditionFailure("\(ended) does not replace the temporary board's window")
    }
    #expect(other.run(other.routing.resolved(answer.request, answer.resolution, active: true)).watchedAgain(over, key: false) != nil)
    #expect(other.routing.resolved(answer.request, answer.resolution, active: true) == [])
    let apart = try #require(other.run(other.routing.request(away)).openedBoard).window
    #expect(try other.read(apart) == [.window(.noteRecent(away))])
}

@Test("T1, T5: an ordinary launch shows one blank board and offers recovery once, and opens no temporary board; a URL event that came before that window showed takes the offer away, whatever became of it; in bench mode a URL that leads to a temporary board says so in one window, never key, and makes, opens, writes and looks for none")
func draftEntrancesRespectLaunchMode() throws {
    let fixture = try HeldDraftsFixture()
    let d = try fixture.leave("a.png")
    let ordinary = try AppDriver(fixture)
    let launched = ordinary.run(ordinary.routing.untitled())
    let blankBoard = try #require(launched.shownBlankBoard)
    #expect(launched == [.window(.showBlankBoard(blankBoard, key: true)), .showRecovery(key: false)])
    #expect(ordinary.routing.recovery.entries.map(\.id) == [d])
    #expect(ordinary.run(ordinary.routing.untitled()) == [])
    #expect(ordinary.routing.windows == [blankBoard])
    #expect(ordinary.routing.drafts.held == [])
    for _ in 1...2 { #expect(ordinary.routing.recover(asked: true).onlyScan != nil) }
    #expect(ordinary.routing.reopen(minimized: [blankBoard]) == [.window(.restore(blankBoard))])
    #expect(ordinary.routing.reopen(minimized: []) == [])

    // The window of a URL event closed before the launch's window showed.
    let opened = try AppDriver(fixture)
    let (board, _) = try #require(opened.run(opened.routing.request(fixture.url("A.tack"))).openedBoard)
    #expect(opened.routing.closed(board) == [])
    let late = opened.run(opened.routing.untitled())
    #expect(late == [.window(.showBlankBoard(try #require(late.shownBlankBoard), key: true))])

    // Bench mode, with D free and then held by another copy of Tack.
    let files = try fixture.files(d)
    let bench = try AppDriver(fixture, bench: true)
    #expect(bench.run(bench.routing.untitled()) == [])
    #expect(bench.routing.reopen(minimized: []) == [])
    for asked in [true, false] { #expect(bench.routing.recover(asked: asked) == []) }
    let words = "Tack is running a benchmark, so it opens no temporary board."
    let free = try #require(bench.lookUp(bench.routing.request(fixture.boardURL(d))).problem(saying: words))
    let elsewhere = try fixture.store.openDraft(d)
    let busy = try #require(bench.lookUp(bench.routing.request(fixture.boardURL(d))).problem(saying: words))
    withExtendedLifetime(elsewhere) {}
    let picked = try #require(bench.lookUp(bench.routing.pick([.url(fixture.url("a.png"))], from: nil)).problem(saying: words))
    #expect(bench.routing.windows == [free, busy, picked])
    #expect(bench.routing.drafts.held == [])
    #expect(bench.routing.recovery == RecoveryList(entries: [], message: nil))
    #expect(try listing(fixture.store.root.filePath) == [d.rawValue])
    #expect(try fixture.files(d) == files)
}

@Test("T4: recovery finds nothing in a store not made yet; a board a crash left with its round on it is offered again with its folder, its date and what happened to it, and nothing but a choice touches it: Reveal names its folder, Later leaves it to the next scan, and Reopen checks it once more and holds it, once; a board held here, or held here since the scan, is not listed, and one another copy of Tack holds is listed with no choice")
func recoveryRescansBeforeReopen() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    try #require(!FileManager.default.fileExists(atPath: fixture.store.root.filePath))
    #expect(app.run(app.routing.recover(asked: false)) == [])
    #expect(app.routing.recovery == RecoveryList(entries: [], message: nil))
    #expect(app.run(app.routing.recover(asked: true)) == [.showRecovery(key: true)])
    #expect(app.routing.recovery == RecoveryList(entries: [], message: "No temporary boards to recover."))

    // D's round was committed and nobody was told.
    let d = try fixture.leave("a.png")
    let round = try #require(try fixture.board(d).rounds.first).id
    let changed = Date(timeIntervalSince1970: 1_700_000_000)
    let manifest = fixture.boardURL(d).appending(path: "board.json").filePath
    try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: manifest)
    let files = try fixture.files(d)
    let entry = RecoveryEntry(
        id: d, folder: fixture.draftFolder(d), state: .recoverable(revision: Revision(1), lastDrop: .committed(round)), changed: changed)
    #expect(app.run(app.routing.recover(asked: false)) == [.showRecovery(key: false)])
    #expect(app.routing.recovery == RecoveryList(entries: [entry], message: nil))
    #expect(app.routing.recovery.title == "1 temporary board to recover")
    #expect(entry.choices == [.reopen, .reveal, .later, .moveToTrash])
    #expect(entry.dateLine { "\(Int($0.timeIntervalSince1970))" } == "Last changed 1700000000")
    #expect(app.routing.choose(.reveal, for: entry, active: true) == [.reveal(fixture.draftFolder(d))])
    #expect(app.routing.choose(.later, for: entry, active: true) == [])
    #expect(app.routing.recovery == RecoveryList(entries: [], message: nil))
    #expect(app.routing.choose(.reopen, for: entry, active: true) == [])
    #expect(app.routing.drafts.held == [])
    #expect(app.routing.windows == [blankBoard])
    #expect(try fixture.files(d) == files)

    // Another copy of Tack holds D, then lets it go.
    do {
        let elsewhere = try fixture.store.openDraft(d)
        #expect(app.run(app.routing.recover(asked: true)) == [.showRecovery(key: true)])
        withExtendedLifetime(elsewhere) {}
    }
    let busy = RecoveryEntry(id: d, folder: fixture.draftFolder(d), state: .inUse, changed: changed)
    #expect(app.routing.recovery.entries == [busy])
    #expect(busy.choices == [])
    #expect(busy.message == "This temporary board is open in another copy of Tack.")
    #expect(app.routing.choose(.reopen, for: busy, active: true) == [])
    _ = app.run(app.routing.recover(asked: true))
    #expect(app.routing.recovery.entries == [entry])

    // Held by another copy since the scan, D is refused, and is listed as in use until the next scan.
    do {
        let elsewhere = try fixture.store.openDraft(d)
        #expect(app.run(app.routing.choose(.reopen, for: entry, active: true)).problem(saying: DraftRequest.busyMessage) != nil)
        withExtendedLifetime(elsewhere) {}
    }
    #expect(app.routing.recovery.entries == [busy])
    #expect(app.routing.recovery.choices(for: busy) == [])
    #expect(app.routing.recovery.choices(for: entry) == [])
    _ = app.run(app.routing.recover(asked: true))
    #expect(app.routing.recovery.entries == [entry])

    // Another board is in D's place by the time Reopen is chosen: it is refused, and D is offered still.
    let aside = try fixture.replaceBoard(of: d)
    let replaced = OpeningRefusal.notReopened(.temporaryBoard(.notADraft(folder: fixture.draftFolder(d).filePath, .boardReplaced)))
    #expect(app.run(app.routing.choose(.reopen, for: entry, active: true)).problem(saying: replaced.message) != nil)
    #expect(app.routing.drafts.held == [])
    #expect(app.routing.recovery.entries == [entry])
    try FileManager.default.removeItem(at: fixture.boardURL(d))
    try #require(rename(aside.filePath, fixture.boardURL(d).filePath) == 0)

    // D is held once, though Reopen is chosen twice: it is listed no more, also by a scan made before.
    let before = try #require(app.routing.recover(asked: false).onlyScan).perform()
    let reopening = app.routing.choose(.reopen, for: entry, active: true)
    #expect(app.routing.recovery == RecoveryList(entries: [entry], message: nil, busy: [d]))
    #expect(app.routing.recovery.choices(for: entry) == [])
    #expect(app.routing.choose(.reopen, for: entry, active: true) == [])
    let reopened = app.run(reopening)
    let (window, _, watch) = try #require(reopened.openedDraft)
    #expect(reopened == [.window(.openDraft(window, d, path: fixture.boardURL(d).filePath, watch: watch, screenOf: nil, key: true))])
    #expect(app.routing.drafts.held == [d])
    #expect(app.routing.recovery == RecoveryList(entries: [], message: nil))
    #expect(try app.read(window) == [.window(.close(blankBoard))])
    #expect(try fixture.files(d) == files)
    #expect(app.routing.recovered(before, active: true) == [])
    #expect(app.run(app.routing.recover(asked: true)) == [.showRecovery(key: true)])
    #expect(app.routing.recovery == RecoveryList(entries: [], message: "No temporary boards to recover."))

    // A store that cannot be read says why, also when a launch looked.
    try #require(chmod(fixture.store.root.filePath, 0) == 0)
    #expect(app.run(app.routing.recover(asked: false)) == [.showRecovery(key: false)])
    try #require(chmod(fixture.store.root.filePath, 0o700) == 0)
    #expect(app.routing.recovery.message == "Couldn’t look for temporary boards. open \(fixture.store.root.filePath): Permission denied.")
}

@Test("T4: recovery puts what a crash stopped in words and changes none of it: a save whose board had moved offers that board where it is, and its folder is gone; a copy half made beside its destination is no board to recover, and its source is as it was; a folder whose record is not one says so with its path, to reveal or leave; a move to the Trash is made only once confirmed, after one more look and under a fresh lease, so a board that changed meanwhile, that another copy of Tack holds or whose folder holds entries its record does not name stays, and why is said once; a folder a crash left before its record was made goes whole")
func recoveryPreservesInterruptedWork() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()

    // S's board had moved to its destination when the crash came.
    let destination = fixture.folder.url.appending(path: "S.tack", directoryHint: .isDirectory)
    let s = try fixture.leave("a.png")
    try {
        let draft = try fixture.store.openDraft(s)
        _ = try BoardDestination.with(destination) { (target) throws(DraftStoreError) in
            try draft.publishMove(to: target, inode: try draft.recordMove(to: target))
        }
    }()
    // C's copy was half made beside its destination.
    let c = try fixture.leave("b.png")
    let staging = fixture.url(".tack-\(UUID().uuidString.lowercased()).copying")
    try FileManager.default.copyItem(at: fixture.boardURL(c), to: staging)
    // I's record is not one.
    let i = try fixture.leave("c.png")
    try Data("not a record".utf8).write(to: fixture.draftFolder(i).appending(path: "draft.json"))
    // The record of U and of V does not name the board made in its folder; V's holds a round.
    let (u, v) = (try fixture.store.reserveDraft().id, try fixture.store.reserveDraft().id)
    for id in [u, v] { _ = try BoardFolder.create(at: fixture.boardURL(id)) }
    #expect(try tack("add", fixture.boardURL(v).filePath, "b.png", in: fixture.folder).status == 0)
    // F's folder holds a file Tack did not make.
    let f = try fixture.leave("a.png")
    try Data("view".utf8).write(to: fixture.draftFolder(f).appending(path: ".DS_Store"))
    // E's folder is empty, and P's holds only the record being written.
    let (e, p) = (try fixture.store.makeDraftFolder(), try fixture.store.makeDraftFolder())
    let temporary = ".draft.json.\(UUID().uuidString.lowercased()).tmp"
    try DraftRecord(id: p, created: Date(timeIntervalSince1970: 1_700_000_000), state: .reserved).encoded()
        .write(to: fixture.draftFolder(p).appending(path: temporary))

    func state(_ id: DraftID, revision: UInt64) throws -> FoundState {
        .recoverable(revision: Revision(revision), lastDrop: .committed(try #require(try fixture.board(id).rounds.first).id))
    }
    let kept = try contents(of: fixture.store.root).filter { !$0.key.hasPrefix(s.rawValue) }
    let copied = try contents(of: staging)
    #expect(app.run(app.routing.recover(asked: true)) == [.showRecovery(key: true)])
    let listed = app.routing.recovery.entries
    #expect(listed.map(\.id.rawValue) == [s, c, i, u, v, f, e, p].map(\.rawValue).sorted())
    #expect(listed.map(\.folder) == listed.map { fixture.draftFolder($0.id) })
    let unread = DraftProblem.recordInvalid("it is not a draft record")
    let states: [DraftID: FoundState] = [
        s: .saved(board: destination.filePath, folderLeft: nil),
        c: try state(c, revision: 1),
        i: .problem(unread),
        u: .nothingAdded,
        v: .recoverable(revision: Revision(1), lastDrop: nil),
        f: try state(f, revision: 1),
        e: .nothingAdded,
        p: .nothingAdded,
    ]
    let entries = Dictionary(uniqueKeysWithValues: listed.map { ($0.id, $0) })
    #expect(entries.mapValues(\.state) == states)
    #expect(try contents(of: fixture.store.root) == kept)
    #expect(try contents(of: staging) == copied)
    #expect(app.routing.windows == [blankBoard])
    #expect(app.routing.drafts.held == [])

    // A saved board opens where it is, and adds a recent as any board does.
    let saved = try #require(entries[s])
    #expect(saved.choices == [.openSaved(destination), .later])
    #expect(saved.message == "It was saved at \(destination.filePath).")
    #expect(saved.changed == (try modified(destination)))
    let (window, _) = try #require(app.run(app.routing.choose(.openSaved(destination), for: saved, active: true)).openedBoard)
    #expect(try app.read(window) == [.window(.close(blankBoard)), .window(.noteRecent(fixture.url("S.tack")))])

    let invalid = try #require(entries[i])
    #expect(invalid.choices == [.reveal, .later])
    #expect(invalid.message == "Tack can’t use it: its draft.json is invalid: it is not a draft record.")
    #expect(app.routing.choose(.moveToTrash, for: invalid, active: true) == [])
    #expect(app.routing.trash(invalid) == [])
    for id in [e, p] {
        #expect(entries[id]?.changed == nil)
        #expect(entries[id]?.dateLine { _ in "a date" } == "Date unavailable")
    }

    // Each of these folders holds more than its record names.
    for (id, names) in [(u, ["Untitled.tack"]), (v, ["Untitled.tack"]), (f, [".DS_Store"])] {
        let entry = try #require(entries[id])
        #expect(app.run(app.routing.choose(.moveToTrash, for: entry, active: true)) == [.confirmTrash(entry)])
        #expect(try contents(of: fixture.store.root) == kept)
        #expect(app.run(app.routing.trash(entry)) == [.showRecovery(key: false)], "\(names)")
        let refused = DraftStoreError.notADraft(folder: fixture.draftFolder(id).filePath, .holdsMore(names))
        #expect(app.routing.recovery.message == "Couldn’t move the board to the Trash. \(refused.message).")
        #expect(app.routing.recovery.choices(for: entry).contains(.moveToTrash))
    }

    // C is at another revision than the one listed, and confirmed, then held by another copy of Tack.
    let before = try #require(entries[c])
    #expect(try tack("add", fixture.boardURL(c).filePath, "a.png", in: fixture.folder).status == 0)
    let changed = try contents(of: fixture.store.root)
    let notMoved = "The board changed since it was listed, so it was not moved to the Trash."
    let outdated = app.routing.trash(before)
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.run(outdated) == [.showRecovery(key: false), .replyToQuit(false)])
    app.routing.quitReplied()
    #expect(app.routing.recovery.message == notMoved)
    let now = try #require(app.routing.recovery.entries.first { $0.id == c })
    #expect(now == RecoveryEntry(id: c, folder: before.folder, state: try state(c, revision: 2), changed: try modified(fixture.boardURL(c))))
    #expect(app.routing.trash(before) == [])
    do {
        let elsewhere = try fixture.store.openDraft(c)
        #expect(app.run(app.routing.trash(now)) == [.showRecovery(key: false)])
        withExtendedLifetime(elsewhere) {}
    }
    #expect(app.routing.recovery.message == notMoved)
    #expect(app.routing.recovery.entries.first { $0.id == c }?.state == .inUse)
    #expect(app.bin.moved == [])
    #expect(try contents(of: fixture.store.root) == changed)

    // E goes, once: the same move made again moves nothing, and neither does one of a folder gone since.
    let empty = try #require(entries[e])
    let move = try #require(app.routing.trash(empty).onlyTrash)
    #expect(app.routing.recovery.busy == [e])
    #expect(app.routing.trash(empty) == [])
    let moved = move.perform(movingToTrash: app.bin.move)
    #expect(app.routing.trashed(moved) == [])
    #expect(app.routing.recovery.message == nil)
    #expect(app.routing.trashed(move.perform(movingToTrash: app.bin.move)) == [])
    #expect(!app.routing.recovery.entries.contains(empty))
    let written = try #require(entries[p])
    let obstacle = app.bin.folder.path(p.rawValue)
    try Data().write(to: URL(filePath: obstacle))
    let blocked = app.routing.trash(written)
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.run(blocked) == [.showRecovery(key: false), .replyToQuit(false)])
    app.routing.quitReplied()
    #expect(app.routing.recovery.message == "Couldn’t move the board to the Trash. Not a directory. \(written.folder.filePath)")
    try FileManager.default.removeItem(atPath: obstacle)
    #expect(app.run(app.routing.trash(written)) == [])
    #expect(app.bin.moved == [empty.folder.filePath, written.folder.filePath])
    #expect(try listing(app.bin.folder.path(e.rawValue)) == [])
    #expect(try listing(app.bin.folder.path(p.rawValue)) == [temporary])
    #expect(try contents(of: fixture.store.root) == changed.filter { !$0.key.hasPrefix(e.rawValue) && !$0.key.hasPrefix(p.rawValue) })
    #expect(app.routing.drafts.held == [])
    #expect(app.routing.windows == [window])

    let gone = try #require(entries[f])
    try FileManager.default.removeItem(at: gone.folder)
    #expect(app.run(app.routing.trash(gone)) == [.showRecovery(key: false)])
    #expect(app.routing.recovery.message == "The board’s folder is gone, so nothing was moved to the Trash.")
    #expect(!app.routing.recovery.entries.contains { $0.id == f })

    // A quit waits for a move confirmed, which goes on when the quit is cancelled, and goes ahead once it is made.
    let last = try fixture.leave("a.png")
    _ = app.run(app.routing.recover(asked: true))
    let confirmed = app.routing.trash(try #require(app.routing.recovery.entries.first { $0.id == last }))
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.routing.offersCancelQuit == true)
    #expect(app.routing.cancelQuit() == [.replyToQuit(false)])
    app.routing.quitReplied()
    #expect(app.routing.recovery.busy == [last])
    #expect(app.routing.requestQuit() == .later([]))
    #expect(app.run(confirmed) == [.replyToQuit(true)])
    #expect(app.bin.moved.last == fixture.draftFolder(last).filePath)
}

/// The path in the folder `folder` of everything it holds, with the bytes of each file.
private func contents(of folder: URL) throws -> [String: Data?] {
    Dictionary(uniqueKeysWithValues: try FileManager.default.subpathsOfDirectory(atPath: folder.filePath).map { path in
        (path, FileManager.default.contents(atPath: folder.appending(path: path).filePath))
    })
}

/// When the board.json of the board at `board` last changed.
private func modified(_ board: URL) throws -> Date? {
    try FileManager.default.attributesOfItem(atPath: board.appending(path: "board.json").filePath)[.modificationDate] as? Date
}

@Test("T5: Save, Save As and zoom follow the key window alone, with a temporary board's window open behind it: none for the blank board, a problem window or no key window, Save As and zoom for a saved board, all three for a temporary board, and zoom alone while a write runs on it; Copy Board Path and Reveal in Finder take the key window's board where it is, and there is none for a window that shows no board; a command that is off does nothing")
func draftMenuTargetsKeyWindow() throws {
    let fixture = try HeldDraftsFixture()
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    let d = try fixture.leave("a.png")
    let (window, _, _) = try #require(app.run(app.routing.request(fixture.boardURL(d))).openedDraft)
    let (windowA, _) = try #require(app.run(app.routing.request(fixture.url("A.tack"))).openedBoard)
    let web = try #require(URL(string: "https://example.com/board.tack"))
    let refused = app.run(app.routing.request(web))
    let problem = try #require(refused.problem(saying: DropRefusal.filesOnly.message))
    #expect(app.routing.windows == [blankBoard, window, windowA, problem])

    let none = MenuEligibility(save: false, saveAs: false, zoom: false)
    for key in [blankBoard, problem, nil] {
        #expect(app.routing.menu(key: key) == none)
        #expect(app.routing.board(in: key) == nil)
    }
    #expect(app.routing.menu(key: windowA) == MenuEligibility(save: false, saveAs: true, zoom: true))
    #expect(app.routing.board(in: windowA)?.filePath == fixture.url("A.tack").filePath)
    #expect(app.routing.menu(key: window) == MenuEligibility(save: true, saveAs: true, zoom: true))
    #expect(app.routing.board(in: window) == fixture.boardURL(d))
    #expect(app.routing.board(in: window)?.filePath == "\(fixture.store.root.filePath)/\(d)/Untitled.tack")

    let s = fixture.url("S.tack")
    for off in [blankBoard, problem, windowA] { #expect(app.routing.save(off, to: s) == []) }
    for off in [blankBoard, problem] { #expect(app.routing.copy(off, to: s) == []) }

    // A write runs on D: its menu comes back once the write ends.
    let adding = app.lookUp(app.routing.drop([.url(fixture.url("b.png"))], on: window))
    try #require(adding.count == 1)
    #expect(app.routing.menu(key: window) == MenuEligibility(save: false, saveAs: false, zoom: true))
    #expect(app.routing.menu(key: windowA) == MenuEligibility(save: false, saveAs: true, zoom: true))
    #expect(app.run(adding) == [.window(.say(.added([]), on: window))])
    #expect(app.routing.menu(key: window) == MenuEligibility(save: true, saveAs: true, zoom: true))
    #expect(!FileManager.default.fileExists(atPath: s.filePath))

    // Saved, the board is at S, and its window is S's.
    app.key = window
    guard case .window(.replace(window, let windowS, _, _, key: true))? = app.run(app.routing.save(window, to: s)).first else {
        preconditionFailure("no window of S took the temporary board's place")
    }
    #expect(app.routing.board(in: windowS)?.filePath == s.filePath)
    #expect(app.routing.menu(key: windowS) == MenuEligibility(save: false, saveAs: true, zoom: true))
    #expect(app.routing.menu(key: window) == none)
    #expect(app.routing.board(in: window) == nil)
}

@Test("T2: what is asked from the blank board is answered there: a picker cancelled does nothing, a recent board no longer there offers to locate it, and Retry opens it once it is back; an image that cannot be added says why, with its path and the system's reason in the details; of two picks the newer counts, whose board closes the blank board once; a URL event refused says so in a window of its own, never key, and leaves the blank board")
func blankBoardCommandsKeepTheirOrigin() throws {
    let fixture = try HeldDraftsFixture()
    let a = fixture.url("A.tack")
    let bytes = try fileBytes(a.appending(path: "board.json").filePath)
    let app = try AppDriver(fixture)
    let blankBoard = try app.launch()
    #expect(app.routing.pick([], from: blankBoard) == [])
    #expect(app.routing.windows == [blankBoard])
    #expect(!FileManager.default.fileExists(atPath: fixture.store.root.filePath))

    // A recent board moved away, then back.
    let away = fixture.url("Away.tack")
    try #require(rename(a.filePath, away.filePath) == 0)
    let locate = [AppEffect.window(.locate(a, message: "Can’t find ‘A.tack’ at \(a.filePath).", from: blankBoard))]
    #expect(app.run(app.routing.pickRecent(a, from: blankBoard)) == locate)
    #expect(app.routing.windows == [blankBoard])

    let gone = fixture.url("gone.png")
    let missing = DropRefusal.lookup(path: gone.filePath, errno: ENOENT)
    #expect(app.run(app.routing.pick([.url(gone)], from: blankBoard)) == [.window(.refuse(missing, on: blankBoard))])
    #expect(missing.message == "Can’t read ‘gone.png’. No such file or directory.")
    #expect(missing.details == "\(gone.filePath): No such file or directory")
    #expect(app.routing.windows == [blankBoard])
    #expect(!FileManager.default.fileExists(atPath: fixture.store.root.filePath))

    let web = try #require(URL(string: "https://example.com/board.tack"))
    let problem = try #require(app.run(app.routing.request(web)).problem(saying: DropRefusal.filesOnly.message))
    #expect(app.routing.windows == [blankBoard, problem])

    // Retry, with the board back; then a newer pick, before the recent board is looked up.
    try #require(rename(away.filePath, a.filePath) == 0)
    #expect(try tack("new", "B.tack", in: fixture.folder).status == 0)
    let b = fixture.url("B.tack")
    let older = app.routing.pickRecent(a, from: blankBoard)
    let newer = app.routing.pick([.url(b)], from: blankBoard)
    #expect(app.run(older) == [])
    let opened = app.run(newer)
    let (windowB, watchB) = try #require(opened.openedBoard)
    #expect(opened == [.window(.openBoard(windowB, path: b.filePath, watch: watchB, screenOf: blankBoard, key: true))])
    #expect(try app.read(windowB) == [.window(.close(blankBoard)), .window(.noteRecent(b))])
    #expect(try app.read(windowB) == [])
    #expect(app.routing.windows == [problem, windowB])
    let retried = app.run(app.routing.pickRecent(a, from: nil))
    let (windowA, watchA) = try #require(retried.openedBoard)
    #expect(retried == [.window(.openBoard(windowA, path: a.filePath, watch: watchA, screenOf: nil, key: true))])
    #expect(app.run(app.routing.pickRecent(a, from: nil)).watchedAgain(windowA, key: true) != nil)
    #expect(try fileBytes(a.appending(path: "board.json").filePath) == bytes)
    #expect(app.routing.drafts.held == [])
}
