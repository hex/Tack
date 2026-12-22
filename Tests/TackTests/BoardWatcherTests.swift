import Foundation
import TackCore
import TackViewer
import Synchronization
import Testing

typealias Reading = Result<BoardSnapshot, TackError>

struct ReadingTimedOut: Error, CustomStringConvertible {
    let seen: Int
    var description: String { "the awaited reading did not arrive; \(seen) readings so far" }
}

/// Every reading the watcher delivers, in order, from its queue.
final class Readings: Sendable {
    private let all = Mutex<[Reading]>([])

    func append(_ reading: Reading) {
        all.withLock { $0.append(reading) }
    }

    var count: Int { all.withLock { $0.count } }

    /// Waits until the readings after the first `start` satisfy `done`, and returns them.
    func wait(from start: Int, until done: ([Reading]) -> Bool) throws -> [Reading] {
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            let current = all.withLock { $0 }
            let fresh = Array(current[min(start, current.count)...])
            if done(fresh) { return fresh }
            guard ContinuousClock.now < deadline else { throw ReadingTimedOut(seen: current.count) }
            usleep(5000)
        }
    }
}

private func revision(of reading: Reading) -> Revision? {
    try? reading.get().board.revision
}

private func error(of reading: Reading) -> TackError? {
    if case .failure(let error) = reading { error } else { nil }
}

private func replaceBoardFile(in board: String, with contents: Data) throws {
    let temporary = board + "/.replacement.tmp"
    try contents.write(to: URL(filePath: temporary))
    #expect(rename(temporary, board + "/board.json") == 0)
}

@Test("The watcher re-reads a board on every change: only a newer revision applies, a bad board.json is reported and the last good board stays")
func watcherFollowsTheBoard() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "w.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 4, height: 3)
    let board = folder.path("w.tack")
    let boardFile = board + "/board.json"

    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
    defer { watcher.stop() }
    var status = BoardStatus()

    // The first reading shows the empty board, at revision 0.
    let opening = try readings.wait(from: 0) { !$0.isEmpty }
    #expect(opening.map { status.apply($0) } == [.board(fit: false)])
    #expect(status.board?.revision == Revision(0))

    // An add from the command arrives as revision 1, applies once, and asks for a fit: the board was empty.
    var seen = readings.count
    let beforeAdd = status
    #expect(try tack("add", "w.tack", "a.png=A", in: folder).status == 0)
    // After board.json, the add made thumbnails/ in the board folder and renamed its file into v1.
    #expect(try listing(board + "/thumbnails") == ["v1"])
    #expect(try listing(board + "/thumbnails/v1").count == 1)
    let addStart = seen
    let added = try readings.wait(from: seen) { $0.contains { revision(of: $0) == Revision(1) } }
    #expect(added.map { status.apply($0) }.filter { $0 != .unchanged } == [.board(fit: true)])
    #expect(status.board?.revision == Revision(1))
    #expect(status.board?.rounds.first?.panels.first?.label == "A")
    #expect(status.problem == nil)
    let goodBoardFile = try fileBytes(boardFile)

    // A dotfile alone, as a killed writer leaves, triggers a re-read that applies nothing.
    seen = readings.count
    #expect(FileManager.default.createFile(atPath: board + "/.board.json.leftover.tmp", contents: Data()))
    let afterDotfile = try readings.wait(from: seen) { !$0.isEmpty }
    #expect(afterDotfile.map { status.apply($0) }.allSatisfy { $0 == .unchanged })
    #expect(status.board?.revision == Revision(1))
    // Every reading since the add, the thumbnail folders' re-reads among them, applied one board.
    var replayed = beforeAdd
    let sinceAdd = try readings.wait(from: addStart) { _ in true }
    #expect(sinceAdd.map { replayed.apply($0) }.filter { $0 != .unchanged } == [.board(fit: true)])

    // A malformed board.json is reported; the board on screen stays at revision 1.
    seen = readings.count
    try replaceBoardFile(in: board, with: Data(#"{"format": 2, "revision": "two", "rounds": [], "marks": []}"#.utf8))
    let broken = try readings.wait(from: seen) { $0.contains { revision(of: $0) == nil } }
    #expect(broken.map { status.apply($0) }.contains(.problemChanged))
    #expect(status.problem == .malformedBoard(
        file: boardFile, at: ".revision", problem: #"expected a whole number of at least 0, found "two""#))
    #expect(status.board?.revision == Revision(1))
    #expect(status.board?.rounds.count == 1)

    // An older revision is reported too, and does not replace the board on screen.
    seen = readings.count
    try replaceBoardFile(in: board, with: Data(#"{"format": 2, "revision": 0, "rounds": [], "marks": []}"#.utf8))
    _ = try readings.wait(from: seen) { $0.contains { revision(of: $0) == Revision(0) } }.map { status.apply($0) }
    #expect(status.problem == .olderRevision(file: boardFile, shown: Revision(1), found: Revision(0)))
    #expect(status.board?.rounds.count == 1)

    // board.json back at the revision on screen clears the problem.
    seen = readings.count
    try replaceBoardFile(in: board, with: goodBoardFile)
    let restored = try readings.wait(from: seen) { $0.contains { revision(of: $0) == Revision(1) } }
    #expect(restored.map { status.apply($0) }.contains(.problemChanged))
    #expect(status.problem == nil)
    #expect(status.board?.revision == Revision(1))

    // A second add arrives as revision 2 and keeps the camera: the board on screen was not empty.
    seen = readings.count
    #expect(try tack("add", "w.tack", "a.png=B", in: folder).status == 0)
    let second = try readings.wait(from: seen) { $0.contains { revision(of: $0) == Revision(2) } }
    #expect(second.map { status.apply($0) }.filter { $0 != .unchanged } == [.board(fit: false)])
    #expect(status.board?.revision == Revision(2))
}

@Test("A board whose folder is missing gives one reading: board-not-found")
func watcherOfAMissingBoard() throws {
    let folder = try TemporaryFolder()
    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: folder.path("gone.tack"))) { readings.append($0) }
    defer { watcher.stop() }
    let only = try readings.wait(from: 0) { !$0.isEmpty }
    var status = BoardStatus()
    #expect(only.map { status.apply($0) } == [.problemChanged])
    #expect(status.problem == .boardNotFound(path: folder.path("gone.tack")))
    #expect(status.board == nil)
}

@Test("A board folder whose real name does not end in .tack, watched directly or through a link whose name does, gives one reading: board-name, and no board")
func watcherOfABoardWithoutTheExtension() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try FileManager.default.moveItem(atPath: folder.path("b.tack"), toPath: folder.path("b.board"))
    try FileManager.default.createSymbolicLink(atPath: folder.path("l.tack"), withDestinationPath: "b.board")
    for name in ["b.board", "l.tack"] {
        let readings = Readings()
        let watcher = BoardWatcher(boardAt: URL(filePath: folder.path(name))) { readings.append($0) }
        defer { watcher.stop() }
        let only = try readings.wait(from: 0) { !$0.isEmpty }
        var status = BoardStatus()
        #expect(only.map { status.apply($0) } == [.problemChanged])
        #expect(status.problem == .boardNameWithoutExtension(path: folder.path("b.board")))
        #expect(status.board == nil)
    }
}

@Test("Once stop() returns no reading arrives: not the first one the watcher queued, nor one for a later change")
func watcherStopsDelivering() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "s.tack", in: folder).status == 0)
    let board = folder.path("s.tack")
    var stopped: [(watcher: BoardWatcher, readings: Readings, countAtStop: Int)] = []
    for _ in 0..<20 {
        let readings = Readings()
        let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
        watcher.stop()
        stopped.append((watcher, readings, readings.count))
    }
    #expect(FileManager.default.createFile(atPath: board + "/.after-stop.tmp", contents: Data()))
    usleep(200_000)
    #expect(stopped.map(\.readings.count) == stopped.map(\.countAtStop))
}

/// Whether a reading has finished, written on the watcher's queue and read on the test's threads.
private final class Flag: Sendable {
    private let value = Atomic(false)

    func set() {
        value.store(true, ordering: .sequentiallyConsistent)
    }

    var isSet: Bool { value.load(ordering: .sequentiallyConsistent) }
}

@Test("stop() returns only once a reading under way has finished")
func watcherStopWaitsForAReadingUnderWay() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "s.tack", in: folder).status == 0)
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let finished = Flag()
    let watcher = BoardWatcher(boardAt: URL(filePath: folder.path("s.tack"))) { _ in
        started.signal()
        release.wait()
        finished.set()
    }
    // Every path out of the test lets the reading finish, so no thread stays blocked.
    defer { release.signal() }
    #expect(started.wait(timeout: .now() + 10) == .success, "the first reading starts")

    // stop() waits for the reading, so it is called from another thread while this one holds the reading.
    let stopReturned = DispatchSemaphore(value: 0)
    let finishedWhenStopReturned = Flag()
    Thread.detachNewThread {
        watcher.stop()
        if finished.isSet { finishedWhenStopReturned.set() }
        stopReturned.signal()
    }
    #expect(stopReturned.wait(timeout: .now() + 0.3) == .timedOut, "stop() returned while the reading was under way")
    release.signal()
    #expect(stopReturned.wait(timeout: .now() + 10) == .success, "stop() returns once the reading finishes")
    #expect(finishedWhenStopReturned.isSet)
}

@Test("A board folder renamed away is reported as board-not-found and the board stays, also once another board is made at its path; renamed back, the problem clears")
func watcherReportsAFolderRenamedAway() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "r.tack", in: folder).status == 0)
    let board = folder.path("r.tack")
    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
    defer { watcher.stop() }
    var status = BoardStatus()
    #expect(try readings.wait(from: 0) { !$0.isEmpty }.map { status.apply($0) } == [.board(fit: false)])

    // Renaming the folder changes no entry inside it; only a rename event on the folder itself brings a read.
    let notFound = TackError.boardNotFound(path: board)
    var seen = readings.count
    #expect(rename(board, folder.path("away.tack")) == 0)
    let away = try readings.wait(from: seen) { $0.contains { error(of: $0) == notFound } }
    #expect(away.map { status.apply($0) }.contains(.problemChanged))
    #expect(status.problem == notFound)
    #expect(status.board?.revision == Revision(0))

    // Another board at the path, then a change in the folder watched: no reading is of the other board.
    // The pause lets every reading of the change land: createFile writes a temporary file and renames it
    // into place, which is two changes.
    #expect(try tack("new", "r.tack", in: folder).status == 0)
    seen = readings.count
    #expect(FileManager.default.createFile(atPath: folder.path("away.tack/.poke.tmp"), contents: Data()))
    _ = try readings.wait(from: seen) { !$0.isEmpty }
    usleep(100_000)
    let poked = try readings.wait(from: seen) { _ in true }
    #expect(poked.allSatisfy { error(of: $0) == notFound })
    try FileManager.default.removeItem(atPath: board)

    seen = readings.count
    #expect(rename(folder.path("away.tack"), board) == 0)
    let back = try readings.wait(from: seen) { $0.contains { revision(of: $0) == Revision(0) } }
    #expect(back.map { status.apply($0) }.contains(.problemChanged))
    #expect(status.problem == nil)
}

@Test("A watcher started again on the same folder keeps the board on screen; on a folder deleted and made again it shows the new board, whatever its revision")
func restartedWatcherFollowsARecreatedBoard() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "re.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 4, height: 3)
    #expect(try tack("add", "re.tack", "a.png=Old", in: folder).status == 0)
    #expect(try tack("add", "re.tack", "a.png=Old", in: folder).status == 0)
    let board = folder.path("re.tack")
    var status = BoardStatus()

    // The window opens the board at revision 2.
    let opened = Readings()
    var watcher = BoardWatcher(boardAt: URL(filePath: board)) { opened.append($0) }
    #expect(try opened.wait(from: 0) { !$0.isEmpty }.map { status.apply($0) } == [.board(fit: true)])
    #expect(status.board?.revision == Revision(2))

    // `tack open` again starts a new watcher on the same folder: revision 2 again changes nothing.
    watcher.stop()
    let again = Readings()
    watcher = BoardWatcher(boardAt: URL(filePath: board)) { again.append($0) }
    #expect(try again.wait(from: 0) { !$0.isEmpty }.map { status.apply($0) } == [.unchanged])

    // An agent's rebuild script, with no pause. The watcher reports board-not-found once its folder has
    // left the path, and every later reading does too: none applies the folder made at the path.
    let seen = again.count
    try FileManager.default.removeItem(atPath: board)
    #expect(try tack("new", "re.tack", in: folder).status == 0)
    #expect(try tack("add", "re.tack", "a.png=New", in: folder).status == 0)
    let notFound = TackError.boardNotFound(path: board)
    _ = try again.wait(from: seen) { $0.contains { error(of: $0) == notFound } }
    watcher.stop()
    let afterRemoval = try again.wait(from: seen) { _ in true }
    #expect(afterRemoval.allSatisfy { error(of: $0) != nil })
    #expect(afterRemoval.last.flatMap(error(of:)) == notFound)
    _ = afterRemoval.map { status.apply($0) }
    #expect(status.problem == notFound)
    #expect(status.board?.revision == Revision(2))

    // `tack open` again: the folder there now is a new board, so its revision 1 replaces revision 2
    // and is fitted.
    let reopened = Readings()
    watcher = BoardWatcher(boardAt: URL(filePath: board)) { reopened.append($0) }
    defer { watcher.stop() }
    #expect(try reopened.wait(from: 0) { !$0.isEmpty }.map { status.apply($0) } == [.board(fit: true)])
    #expect(status.board?.revision == Revision(1))
    #expect(status.board?.rounds.first?.panels.first?.label == "New")
    #expect(status.problem == nil)
}

/// The board at `board` as a watcher's first reading gives it.
func readSnapshot(_ board: String) throws -> BoardSnapshot {
    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
    defer { watcher.stop() }
    return try #require(try readings.wait(from: 0) { !$0.isEmpty }.first).get()
}

/// Runs `tack mark` on the board named `board` in `folder` with one batch at `revision`, which must land.
func mark(_ board: String, revision: Int, _ ops: [[String: Any]], in folder: TemporaryFolder) throws {
    let batch = folder.path("batch-\(revision).json")
    try JSONSerialization.data(withJSONObject: ["revision": revision, "ops": ops]).write(to: URL(fileURLWithPath: batch))
    let result = try tack("mark", board, batch, in: folder)
    try #require(result.status == 0, "\(result.stderr)")
}

let markM = "m-00000000-0000-4000-8000-0000000000a1"
let markN = "m-00000000-0000-4000-8000-0000000000a2"

/// An overlay whose tiles stand for their own pixels and texture.
typealias TestOverlay = MarkOverlay<MarkTileKey, MarkTileKey>

/// A line mark on a panel id or the board, of width 2.
func line(_ id: String, on target: String, from: [Double], to: [Double]) -> [String: Any] {
    var record: [String: Any] = ["op": "create", "id": id, "type": "line", "from": from, "to": to, "width": 2]
    record["on"] = target
    return record
}

/// What a worker makes of `request` before it draws: the painter, which refuses a mark too large for
/// the tile. The tile's key stands for its pixels.
func paint(_ request: MarkTileRequest) -> Result<MarkTileKey, TackError> {
    Result { () throws(TackError) -> MarkTileKey in
        _ = try MarkPainter(
            marks: request.marks, layout: request.layout, origin: request.origin, scale: request.scale,
            width: request.width, height: request.height)
        return request.key
    }
}

/// Paints every tile `overlay` asks for in frames drawn with `camera`, uploads them and completes
/// their frames, until a frame asks for none. Returns that frame's plan.
@discardableResult
func settle(_ overlay: inout TestOverlay, camera: Camera, viewport: Viewport) -> MarkDrawPlan<MarkTileKey> {
    while true {
        let plan = overlay.plan(camera: camera, viewport: viewport)
        let requests = overlay.takeRequests(limit: .max)
        for request in requests {
            let kept = overlay.prepared(request.key, paint(request))
            #expect(kept)
        }
        let uploaded = overlay.upload(while: { _ in true }) { $0 }
        overlay.uploadsCompleted(uploaded, failure: nil)
        if requests.isEmpty && uploaded.isEmpty { return plan }
    }
}

/// Applies each of `readings` as a window does: each board the status takes, the overlay takes too.
/// Returns what the overlay asks of the canvas for each.
@discardableResult
func show(_ readings: [Reading], status: inout BoardStatus, overlay: inout TestOverlay) -> [ShowAction] {
    readings.compactMap { reading in
        guard case .board(let fit) = status.apply(reading) else { return nil }
        return overlay.accept(status.shown!, fit: fit)
    }
}

/// Whether `action` keeps the layout, the camera and every image request: nil when it does, otherwise
/// whether it fits the new layout.
func layOutFits(_ action: ShowAction) -> Bool? {
    switch action {
    case .marksOnly: nil
    case .layOut(_, let fit): fit
    }
}

/// Scale 1, the scene's origin at the view's top-left corner.
let restingCamera = Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))
/// 300 x 200 device pixels: one cell at scale 1.
let smallView = Viewport(size: ViewSize(width: 300, height: 200), backingScale: 1)

@Test("A refused batch, a malformed board.json and an older revision leave the marks on screen as they were, and a good read at their revision clears the problem without replacing them")
func badReadKeepsInk() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "k.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    let added = try tack("add", "k.tack", "a.png=A", in: folder).output(AddOutput.self)
    let board = folder.path("k.tack")
    let boardFile = board + "/board.json"
    let revisionOne = try fileBytes(boardFile)

    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
    defer { watcher.stop() }
    var status = BoardStatus()
    var overlay = TestOverlay()
    var applied = 0
    @discardableResult
    func showUntil(_ arrived: @escaping (Reading) -> Bool) throws -> [ShowAction] {
        let fresh = try readings.wait(from: applied) { $0.contains(where: arrived) }
        applied += fresh.count
        return show(fresh, status: &status, overlay: &overlay)
    }
    try showUntil { revision(of: $0) == Revision(1) }

    try mark("k.tack", revision: 1, [line(markM, on: added.panels[0].id, from: [10, 10], to: [40, 30])], in: folder)
    try showUntil { revision(of: $0) == Revision(2) }
    let shown = settle(&overlay, camera: restingCamera, viewport: smallView)
    let generation = try #require(overlay.displayed)
    #expect(generation.revision == Revision(2))
    #expect(generation.marks.map(\.id.rawValue) == [markM])
    #expect(shown.draws.map(\.key) == [MarkTileKey(generation: generation.number, scale: MarkScale(covering: 1), cell: MarkCell(column: 0, row: 0))])
    let revisionTwo = try fileBytes(boardFile)

    // A batch made against revision 1 is refused and writes nothing.
    try JSONSerialization.data(withJSONObject: ["revision": 1, "ops": [["op": "delete", "id": markM]]])
        .write(to: URL(fileURLWithPath: folder.path("stale.json")))
    let refused = try tack("mark", "k.tack", "stale.json", in: folder)
    #expect(refused.status == 1)
    #expect(refused.error?["error"] == "revision-conflict")
    #expect(try fileBytes(boardFile) == revisionTwo)

    // Each replacement is read before the next, so no reading stands for two.
    var problems: [String?] = []
    var shownRevisions: [Revision?] = []
    var drawnMarks: [[String]] = []
    let replacements: [(contents: Data, arrived: (Reading) -> Bool)] = [
        (Data("not json".utf8), { revision(of: $0) == nil }),
        (revisionOne, { revision(of: $0) == Revision(1) }),
        (revisionTwo, { revision(of: $0) == Revision(2) }),
    ]
    for replacement in replacements {
        try replaceBoardFile(in: board, with: replacement.contents)
        // None of these readings shows a board: the canvas is asked for nothing and no new set waits.
        let actions = try showUntil(replacement.arrived)
        #expect(actions.isEmpty)
        #expect(overlay.pending == nil)
        let plan = overlay.plan(camera: restingCamera, viewport: smallView)
        problems.append(status.problem?.code)
        shownRevisions.append(status.board?.revision)
        drawnMarks.append(overlay.displayed?.marks.map(\.id.rawValue) ?? [])
        #expect(overlay.displayed?.number == generation.number)
        #expect(plan.draws.map(\.key) == shown.draws.map(\.key))
    }
    #expect(problems == ["malformed-board", "older-revision", nil])
    #expect(shownRevisions == [Revision(2), Revision(2), Revision(2)])
    #expect(drawnMarks == [[markM], [markM], [markM]])
}

@Test("Creating, replacing and deleting a mark each change only the marks: the layout, the camera and every image and label request stay, and each new set replaces the last whole once its tiles are ready")
func marksOnlyKeepsImageWork() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "o.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    let added = try tack("add", "o.tack", "a.png=\u{e9}", in: folder).output(AddOutput.self)
    let panel = added.panels[0].id
    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: folder.path("o.tack"))) { readings.append($0) }
    defer { watcher.stop() }
    var status = BoardStatus()
    var overlay = TestOverlay()
    var applied = 0
    func showUntil(_ revision: Revision) throws -> [ShowAction] {
        let fresh = try readings.wait(from: applied) { $0.contains { (try? $0.get().board.revision) == revision } }
        applied += fresh.count
        return show(fresh, status: &status, overlay: &overlay)
    }
    #expect(try showUntil(Revision(1)).map(layOutFits) == [true])
    settle(&overlay, camera: restingCamera, viewport: smallView)
    var generations = [try #require(overlay.displayed).number]

    let batches: [[[String: Any]]] = [
        [line(markM, on: panel, from: [10, 10], to: [40, 30])],
        [line(markM, on: panel, from: [10, 10], to: [60, 40]).merging(["op": "replace"]) { $1 }],
        [["op": "delete", "id": markM]],
    ]
    var actions: [ShowAction] = []
    var revisions: [Revision] = []
    var ids: [[String]] = []
    var ends: [MarkPoint] = []
    for (index, batch) in batches.enumerated() {
        try mark("o.tack", revision: index + 1, batch, in: folder)
        actions += try showUntil(Revision(UInt64(index + 2)))
        settle(&overlay, camera: restingCamera, viewport: smallView)
        let displayed = try #require(overlay.displayed)
        generations.append(displayed.number)
        revisions.append(displayed.revision)
        ids.append(displayed.marks.map(\.id.rawValue))
        for case .line(let segment, _) in displayed.marks.map(\.shape) {
            ends.append(segment.to)
        }
    }
    // Three decisions to change the marks alone: no fit, no layout, no load.
    #expect(actions.map(layOutFits) == [nil, nil, nil])
    #expect(revisions == [Revision(2), Revision(3), Revision(4)])
    #expect(ids == [[markM], [markM], []])
    #expect(ends == [MarkPoint(x: 40, y: 30)!, MarkPoint(x: 60, y: 40)!])
    // Each batch displayed one new generation.
    #expect(Set(generations).count == 4)

    // Revision 5 spells the label with other bytes for the same letter, e and a combining accent
    // for é: the canvas is asked to lay the board out and load it, not only to change its marks.
    let boardFile = folder.path("o.tack") + "/board.json"
    var document = try #require(try JSONSerialization.jsonObject(with: fileBytes(boardFile)) as? [String: Any])
    var rounds = try #require(document["rounds"] as? [[String: Any]])
    var panels = try #require(rounds[0]["panels"] as? [[String: Any]])
    #expect(panels[0]["label"] as? String == "\u{e9}")
    panels[0]["label"] = "e\u{301}"
    rounds[0]["panels"] = panels
    document["rounds"] = rounds
    document["revision"] = 5
    try replaceBoardFile(in: folder.path("o.tack"), with: JSONSerialization.data(withJSONObject: document))
    #expect(try showUntil(Revision(5)).map(layOutFits) == [false])
    #expect(status.board?.rounds[0].panels[0].label.map { Array($0.utf8) } == [0x65, 0xCC, 0x81])
}

@Test("A new set of marks shows only once the GPU has finished the frame that uploads its tiles: while that frame is out the set before stays, a frame the GPU does not finish leaves it there with a problem, and the next revision's finished frame changes the marks once")
func marksChangeOnlyAfterTheirUpload() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "u.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    let panel = try tack("add", "u.tack", "a.png=A", in: folder).output(AddOutput.self).panels[0].id
    let board = folder.path("u.tack")
    var overlay = TestOverlay()
    try mark("u.tack", revision: 1, [line(markM, on: panel, from: [10, 10], to: [40, 30])], in: folder)
    _ = overlay.accept(try readSnapshot(board), fit: true)
    let original = settle(&overlay, camera: restingCamera, viewport: smallView).draws.map(\.key)
    let shownM = try #require(overlay.displayed)
    #expect(original.count == 1)
    var generations: [Int?] = []
    /// A frame's draws, which must be the first set's, whole.
    func expectOriginal(sourceLocation: SourceLocation = #_sourceLocation) {
        let plan = overlay.plan(camera: restingCamera, viewport: smallView)
        generations.append(overlay.displayed?.number)
        #expect(plan.draws.map(\.key) == original, sourceLocation: sourceLocation)
    }
    /// Paints the tiles the next frame wants and puts them in a frame, which it returns unfinished.
    func submit() -> [MarkTileKey] {
        _ = overlay.plan(camera: restingCamera, viewport: smallView)
        for request in overlay.takeRequests(limit: .max) {
            let kept = overlay.prepared(request.key, paint(request))
            #expect(kept)
        }
        return overlay.upload(while: { _ in true }) { $0 }
    }

    // Revision 3 moves M's end. Its tile is in a frame the GPU has not finished: revision 2 stays.
    try mark("u.tack", revision: 2, [line(markM, on: panel, from: [10, 10], to: [60, 40]).merging(["op": "replace"]) { $1 }], in: folder)
    #expect(layOutFits(overlay.accept(try readSnapshot(board), fit: false)) == nil)
    let unfinished = submit()
    #expect(unfinished.map(\.cell) == [MarkCell(column: 0, row: 0)])
    expectOriginal()
    #expect(overlay.pending?.revision == Revision(3))
    #expect(overlay.problems == [])
    // The GPU does not finish that frame: revision 2 stays, and the window says why.
    overlay.uploadsCompleted(unfinished, failure: "the GPU lost the device")
    expectOriginal()
    #expect(overlay.pending?.revision == Revision(3))
    #expect(overlay.problems == [.uploadFailed(texture: "marks of revision 3, cell 0,0 at 1.0x", reason: "the GPU lost the device")])

    // Revision 4 moves the end again. Revision 2 stays while its frame is out, and goes when it ends.
    try mark("u.tack", revision: 3, [line(markM, on: panel, from: [10, 10], to: [70, 45]).merging(["op": "replace"]) { $1 }], in: folder)
    #expect(layOutFits(overlay.accept(try readSnapshot(board), fit: false)) == nil)
    let finishing = submit()
    #expect(finishing.map(\.cell) == [MarkCell(column: 0, row: 0)])
    expectOriginal()
    #expect(overlay.problems == [])
    overlay.uploadsCompleted(finishing, failure: nil)
    let changed = overlay.plan(camera: restingCamera, viewport: smallView)
    let shownFour = try #require(overlay.displayed)
    #expect(shownFour.revision == Revision(4))
    #expect(overlay.pending == nil)
    #expect(changed.draws.map(\.key) == finishing)
    #expect(generations == [shownM.number, shownM.number, shownM.number])
    #expect(shownFour.number != shownM.number)
}

@Test("A set of marks that a newer one replaces before it shows leaves nothing behind: a tile still being painted for it is not kept, and the end of a frame that uploaded one of its tiles, finished by the GPU or not, changes neither what the window draws nor what it reports")
func replacedSetLeavesNothing() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "w.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 600, height: 60)
    #expect(try tack("add", "w.tack", "a.png", in: folder).status == 0)
    let board = folder.path("w.tack")
    // 600 x 200 device pixels at scale 1: two cells in a row.
    let view = Viewport(size: ViewSize(width: 600, height: 200), backingScale: 1)
    var overlay = TestOverlay()
    try mark("w.tack", revision: 1, [line(markM, on: "board", from: [10, 15], to: [550, 15])], in: folder)
    _ = overlay.accept(try readSnapshot(board), fit: true)
    let original = settle(&overlay, camera: restingCamera, viewport: view).draws.map(\.key)
    let shownM = try #require(overlay.displayed)
    #expect(original.map(\.cell) == [MarkCell(column: 0, row: 0), MarkCell(column: 1, row: 0)])

    // Revision 3 adds N. Its first tile is in a frame the GPU has not finished, and its second is
    // still being painted.
    try mark("w.tack", revision: 2, [line(markN, on: "board", from: [450, 30], to: [550, 30])], in: folder)
    #expect(layOutFits(overlay.accept(try readSnapshot(board), fit: false)) == nil)
    let replaced = try #require(overlay.pending)
    _ = overlay.plan(camera: restingCamera, viewport: view)
    let requests = overlay.takeRequests(limit: .max)
    try #require(requests.count == 2)
    #expect(requests.map(\.key) == original.map { MarkTileKey(generation: replaced.number, scale: $0.scale, cell: $0.cell) })
    let keptFirst = overlay.prepared(requests[0].key, paint(requests[0]))
    #expect(keptFirst)
    let unfinished = overlay.upload(while: { _ in true }) { $0 }
    #expect(unfinished == [requests[0].key])

    // Revision 4 moves N, and replaces revision 3 before it shows. The second tile's painting ends.
    try mark("w.tack", revision: 3, [line(markN, on: "board", from: [450, 30], to: [550, 40]).merging(["op": "replace"]) { $1 }], in: folder)
    #expect(layOutFits(overlay.accept(try readSnapshot(board), fit: false)) == nil)
    let newest = try #require(overlay.pending)
    #expect(newest.revision == Revision(4))
    let keptLate = overlay.prepared(requests[1].key, paint(requests[1]))
    try #require(!keptLate)

    // The frame that uploaded revision 3's first tile ends, unfinished in one case and finished in
    // the other: revision 2 stays whole, revision 4 waits, and the window reports nothing.
    for failure in ["the GPU lost the device", nil] {
        var ended = overlay
        ended.uploadsCompleted(unfinished, failure: failure)
        let plan = ended.plan(camera: restingCamera, viewport: view)
        let outcome = failure ?? "a finished frame"
        #expect(ended.problems == [], "\(outcome)")
        #expect(plan.draws.map(\.key) == original, "\(outcome)")
        #expect(ended.displayed?.number == shownM.number, "\(outcome)")
        #expect(ended.pending?.number == newest.number, "\(outcome)")
        let wanted = ended.takeRequests(limit: .max).map(\.key)
        #expect(wanted == original.map { MarkTileKey(generation: newest.number, scale: $0.scale, cell: $0.cell) }, "\(outcome)")
    }
}

@Test("A tile painted for a generation a newer one replaced is dropped: the marks on screen stay whole until the newest set is ready, and nothing from the folder before is taken once tack open finds a new one at the path")
func latePreparationCannotResurrectInk() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "l.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    let panel = try tack("add", "l.tack", "a.png=A", in: folder).output(AddOutput.self).panels[0].id
    let board = folder.path("l.tack")
    let opened = Readings()
    var readings = opened
    var watcher = BoardWatcher(boardAt: URL(filePath: board)) { opened.append($0) }
    var status = BoardStatus()
    var overlay = TestOverlay()
    var applied = 0
    func showUntil(_ revision: Revision) throws -> [ShowAction] {
        let fresh = try readings.wait(from: applied) { $0.contains { (try? $0.get().board.revision) == revision } }
        applied += fresh.count
        return show(fresh, status: &status, overlay: &overlay)
    }
    _ = try showUntil(Revision(1))
    try mark("l.tack", revision: 1, [line(markM, on: panel, from: [10, 10], to: [40, 30])], in: folder)
    _ = try showUntil(Revision(2))
    let original = settle(&overlay, camera: restingCamera, viewport: smallView).draws.map(\.key)
    let shownM = try #require(overlay.displayed)
    #expect(shownM.marks.map(\.id.rawValue) == [markM])
    var generations = [shownM.number]
    // A copy of the folder as it is now, to stand at the board's path later.
    try FileManager.default.copyItem(atPath: board, toPath: folder.path("copy.tack"))
    func expectShownM(sourceLocation: SourceLocation = #_sourceLocation) {
        let plan = overlay.plan(camera: restingCamera, viewport: smallView)
        #expect(overlay.displayed?.number == shownM.number, sourceLocation: sourceLocation)
        #expect(plan.draws.map(\.key) == original, sourceLocation: sourceLocation)
    }

    // Revision 3 replaces M; its tile is held.
    try mark("l.tack", revision: 2, [line(markM, on: panel, from: [10, 10], to: [60, 40]).merging(["op": "replace"]) { $1 }], in: folder)
    #expect(try showUntil(Revision(3)).map(layOutFits) == [nil])
    _ = overlay.plan(camera: restingCamera, viewport: smallView)
    let heldThree = overlay.takeRequests(limit: .max)
    #expect(heldThree.count == 1)
    expectShownM()

    // Revision 4 deletes M and creates N; its tile is held too, and M stays whole.
    try mark("l.tack", revision: 3, [["op": "delete", "id": markM], line(markN, on: "board", from: [5, 5], to: [90, 100])], in: folder)
    #expect(try showUntil(Revision(4)).map(layOutFits) == [nil])
    _ = overlay.plan(camera: restingCamera, viewport: smallView)
    let heldFour = overlay.takeRequests(limit: .max)
    #expect(heldFour.map(\.marks).map { $0.map(\.id.rawValue) } == [[markN]])
    expectShownM()

    // Revision 4's tile, then revision 3's late one: only revision 4 is displayed.
    let keptFour = overlay.prepared(heldFour[0].key, paint(heldFour[0]))
    #expect(keptFour)
    settle(&overlay, camera: restingCamera, viewport: smallView)
    generations.append(try #require(overlay.displayed).number)
    let keptThree = overlay.prepared(heldThree[0].key, paint(heldThree[0]))
    #expect(!keptThree)
    let afterLate = settle(&overlay, camera: restingCamera, viewport: smallView)
    let shownN = try #require(overlay.displayed)
    generations.append(shownN.number)
    #expect(shownN.revision == Revision(4))
    #expect(shownN.marks.map(\.id.rawValue) == [markN])
    #expect(afterLate.draws.map(\.key.generation) == [shownN.number])
    #expect(generations == [shownM.number, shownN.number, shownN.number])

    // A tile of revision 4 at 2x is under way when tack open finds a new board made at the path.
    _ = overlay.plan(camera: Camera(scale: 2, offset: DevicePoint(x: 0, y: 0)), viewport: smallView)
    let underWay = overlay.takeRequests(limit: .max)
    #expect(underWay.map(\.key.generation) == [shownN.number])
    // tack open then finds another folder at the path: the copy made at revision 2, which has the same
    // panel in the same place, and M as it first was.
    watcher.stop()
    try FileManager.default.removeItem(atPath: board)
    #expect(rename(folder.path("copy.tack"), board) == 0)
    let again = Readings()
    readings = again
    applied = 0
    watcher = BoardWatcher(boardAt: URL(filePath: board)) { again.append($0) }
    defer { watcher.stop() }
    #expect(try showUntil(Revision(2)).map(layOutFits) == [true])
    // N goes at once, though the copy lays its panel out as the folder before did.
    #expect(overlay.displayed == nil)
    let replacement = try #require(overlay.pending)
    #expect(replacement.revision == Revision(2))
    #expect(overlay.plan(camera: restingCamera, viewport: smallView).draws.isEmpty)
    // The copy's tile is painted and the frame that uploads it held. Meanwhile the tile under way for
    // the folder before arrives, and the frame that uploaded N's tile ends: neither is taken or drawn.
    let copied = overlay.takeRequests(limit: .max)
    #expect(copied.map(\.key.generation) == [replacement.number])
    #expect(copied.map(\.marks).map { $0.map(\.id.rawValue) } == [[markM]])
    let keptCopy = overlay.prepared(copied[0].key, paint(copied[0]))
    #expect(keptCopy)
    let held = overlay.upload(while: { _ in true }) { $0 }
    #expect(held == copied.map(\.key))
    let keptOld = overlay.prepared(underWay[0].key, paint(underWay[0]))
    #expect(!keptOld)
    overlay.uploadsCompleted(afterLate.draws.map(\.key), failure: nil)
    #expect(overlay.plan(camera: restingCamera, viewport: smallView).draws.isEmpty)
    #expect(overlay.displayed == nil)
    // The held frame ends: the copy's marks show.
    overlay.uploadsCompleted(held, failure: nil)
    let shownCopy = overlay.plan(camera: restingCamera, viewport: smallView)
    #expect(overlay.displayed?.number == replacement.number)
    #expect(overlay.displayed?.marks.map(\.id.rawValue) == [markM])
    #expect(shownCopy.draws.map(\.key) == copied.map(\.key))
}

@Test("A board with no marks, found at the path of one whose marks are on screen, shows at once with none: it waits for no frame, a tile still being painted for the folder before is not kept, and none of that folder's tiles is drawn")
func emptyReplacementShowsAtOnce() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "e.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    #expect(try tack("add", "e.tack", "a.png=A", in: folder).status == 0)
    let board = folder.path("e.tack")
    try mark("e.tack", revision: 1, [line(markM, on: "board", from: [10, 10], to: [40, 30])], in: folder)
    var status = BoardStatus()
    var overlay = TestOverlay()
    #expect(show([.success(try readSnapshot(board))], status: &status, overlay: &overlay).map(layOutFits) == [true])
    let original = settle(&overlay, camera: restingCamera, viewport: smallView).draws.map(\.key)
    let shownM = try #require(overlay.displayed)
    #expect(shownM.marks.map(\.id.rawValue) == [markM])
    #expect(original.count == 1)
    // A tile of M at 2x is still being painted.
    _ = overlay.plan(camera: Camera(scale: 2, offset: DevicePoint(x: 0, y: 0)), viewport: smallView)
    let underWay = overlay.takeRequests(limit: .max)
    try #require(underWay.map(\.key.generation) == [shownM.number])

    // tack open then finds another board made at the path: another panel, and no marks.
    try FileManager.default.removeItem(atPath: board)
    #expect(try tack("new", "e.tack", in: folder).status == 0)
    try writeImage(folder.path("b.png"), width: 100, height: 60, shade: 2)
    let added = try tack("add", "e.tack", "b.png=B", in: folder).output(AddOutput.self)
    #expect(show([.success(try readSnapshot(board))], status: &status, overlay: &overlay).map(layOutFits) == [true])
    // Before any frame, the board with no marks is the one displayed, laid out with its own panel, and
    // nothing waits.
    #expect(overlay.pending == nil)
    let empty = try #require(overlay.displayed)
    #expect(empty.number != shownM.number)
    #expect(empty.revision == Revision(1))
    #expect(empty.marks.isEmpty)
    #expect(empty.layout.placements.map(\.panel.id.rawValue) == added.panels.map(\.id))
    #expect(empty.layout.placements.map(\.panel.label) == ["B"])

    // The tile under way for the folder before arrives.
    let keptOld = overlay.prepared(underWay[0].key, paint(underWay[0]))
    #expect(!keptOld)
    let plan = overlay.plan(camera: restingCamera, viewport: smallView)
    #expect(plan.draws.isEmpty)
    #expect(overlay.takeRequests(limit: .max).isEmpty)
    #expect(overlay.upload(while: { _ in true }) { $0 } == [])
    #expect(overlay.displayed?.number == empty.number)
    #expect(overlay.pending == nil)
}

@Test("A marks-only change swaps the whole set at once; a board whose panels move shows its new layout at once with no marks, takes no tile painted before, and shows its marks once every tile is ready")
func layoutChangeClearsOldTiles() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "c.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    try writeImage(folder.path("b.png"), width: 100, height: 60, shade: 1)
    let added = try tack("add", "c.tack", "-c", "2", "a.png=A", "b.png=B", in: folder).output(AddOutput.self)
    let first = added.panels[0].id
    let board = folder.path("c.tack")
    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
    defer { watcher.stop() }
    var status = BoardStatus()
    var overlay = TestOverlay()
    var applied = 0
    func showUntil(_ revision: Revision) throws -> [ShowAction] {
        let fresh = try readings.wait(from: applied) { $0.contains { (try? $0.get().board.revision) == revision } }
        applied += fresh.count
        return show(fresh, status: &status, overlay: &overlay)
    }
    // At 2x a 600 x 300 view shows scene (0, 0) to (300, 150): the board's two cells, 240 across.
    let camera = Camera(scale: 2, offset: DevicePoint(x: 0, y: 0))
    let view = Viewport(size: ViewSize(width: 600, height: 300), backingScale: 1)
    let cells = [MarkCell(column: 0, row: 0), MarkCell(column: 1, row: 0)]
    func keys(_ generation: Int) -> [MarkTileKey] {
        cells.map { MarkTileKey(generation: generation, scale: MarkScale(covering: 2), cell: $0) }
    }
    _ = try showUntil(Revision(1))
    try mark("c.tack", revision: 1, [line(markM, on: first, from: [10, 10], to: [40, 30])], in: folder)
    _ = try showUntil(Revision(2))
    #expect(settle(&overlay, camera: camera, viewport: view).draws.map(\.key) == keys(try #require(overlay.displayed).number))
    let two = try #require(overlay.displayed)
    #expect(two.layout.placements.map(\.imageFrame.origin) == [ScenePoint(x: 0, y: 48), ScenePoint(x: 180, y: 48)])

    // Revision 3 moves M's end. With one tile of it held, revision 2 stays, whole.
    try mark("c.tack", revision: 2, [line(markM, on: first, from: [10, 10], to: [60, 40]).merging(["op": "replace"]) { $1 }], in: folder)
    #expect(try showUntil(Revision(3)).map(layOutFits) == [nil])
    _ = overlay.plan(camera: camera, viewport: view)
    let three = overlay.takeRequests(limit: .max)
    #expect(three.map(\.key.cell) == cells)
    let keptFirst = overlay.prepared(three[0].key, paint(three[0]))
    #expect(keptFirst)
    let waiting = settle(&overlay, camera: camera, viewport: view)
    #expect(overlay.displayed?.revision == Revision(2))
    #expect(waiting.draws.map(\.key) == keys(two.number))
    let keptLast = overlay.prepared(three[1].key, paint(three[1]))
    #expect(keptLast)
    let swapped = settle(&overlay, camera: camera, viewport: view)
    let shownThree = try #require(overlay.displayed)
    #expect(shownThree.revision == Revision(3))
    #expect(swapped.draws.map(\.key) == keys(three[0].key.generation))
    // A tile of revision 3 at 4x is under way when the layout changes, and the other waits its turn.
    _ = overlay.plan(camera: Camera(scale: 4, offset: DevicePoint(x: 0, y: 0)), viewport: view)
    let late = try #require(overlay.takeRequests(limit: 1).first)
    #expect(late.key.generation == shownThree.number)

    // Revision 4 holds the same folder, panels, images and marks, its panels in reverse order: M's
    // panel moves from (0, 48) to (180, 48).
    let boardFile = board + "/board.json"
    var document = try #require(try JSONSerialization.jsonObject(with: fileBytes(boardFile)) as? [String: Any])
    var rounds = try #require(document["rounds"] as? [[String: Any]])
    rounds[0]["panels"] = try #require(rounds[0]["panels"] as? [Any]).reversed() as [Any]
    document["rounds"] = rounds
    document["revision"] = 4
    try replaceBoardFile(in: board, with: JSONSerialization.data(withJSONObject: document))
    let shownFour = try showUntil(Revision(4))
    #expect(shownFour.map(layOutFits) == [false])
    guard case .layOut(let layout, _)? = shownFour.first else { throw ReadingTimedOut(seen: applied) }
    let moved = try #require(layout.placements.first { $0.panel.id.rawValue == first }).imageFrame
    #expect(moved == SceneRect(x: 180, y: 48, width: 100, height: 60))
    // Revision 3's waiting tile is never painted, even before a frame plans revision 4.
    #expect(overlay.takeRequests(limit: .max).isEmpty)

    // The new layout shows at once, with no marks; one tile held, then the late tile of revision 3.
    _ = overlay.plan(camera: camera, viewport: view)
    let four = overlay.takeRequests(limit: .max)
    #expect(four.map(\.key.cell) == cells)
    let keptFourFirst = overlay.prepared(four[0].key, paint(four[0]))
    #expect(keptFourFirst)
    let empty = settle(&overlay, camera: camera, viewport: view)
    #expect(overlay.displayed == nil)
    #expect(empty.draws.isEmpty)
    #expect(empty.projection.deviceRect(of: moved) == DeviceRect(x: 360, y: 96, width: 200, height: 120))
    let keptLate = overlay.prepared(late.key, paint(late))
    #expect(!keptLate)
    #expect(settle(&overlay, camera: camera, viewport: view).draws.isEmpty)
    #expect(overlay.displayed == nil)

    let keptFourLast = overlay.prepared(four[1].key, paint(four[1]))
    #expect(keptFourLast)
    let installed = settle(&overlay, camera: camera, viewport: view)
    let shown = try #require(overlay.displayed)
    #expect(shown.revision == Revision(4))
    #expect(installed.draws.map(\.key) == keys(four[0].key.generation))
    #expect(shown.layout.placements.first { $0.panel.id.rawValue == first }?.imageFrame == moved)
}

@Test("A tile the painter refuses keeps the whole set on screen and installs nothing of the new one, and the window's problem lines name the mark however many other problems it has")
func refusedTileKeepsCompleteOverlay() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "z.tack", in: folder).status == 0)
    // Nine images 16,384 wide in one row: the board is 9 x 16,384 + 8 x 80 = 148,096 wide.
    let images = try (1...9).map { index in
        let name = "wide-\(index).png"
        try writeImage(folder.path(name), width: 16_384, height: 60, shade: index)
        return name
    }
    #expect(try tack(["add", "z.tack", "-c", "9"] + images, in: folder).status == 0)
    let board = folder.path("z.tack")
    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
    defer { watcher.stop() }
    var status = BoardStatus()
    var overlay = TestOverlay()
    var applied = 0
    func showUntil(_ revision: Revision) throws -> [ShowAction] {
        let fresh = try readings.wait(from: applied) { $0.contains { (try? $0.get().board.revision) == revision } }
        applied += fresh.count
        return show(fresh, status: &status, overlay: &overlay)
    }
    _ = try showUntil(Revision(1))
    #expect(status.board.map { BoardLayout(board: $0).bounds.size.width } == 148_096)

    // At 32x a cell is 480 / 32 = 15 scene pixels: a 480 x 960 view at the origin needs two, one above
    // the other. Each bitmap reaches 16 / 32 = 0.5 past its cell.
    let camera = Camera(scale: 32, offset: DevicePoint(x: 0, y: 0))
    let view = Viewport(size: ViewSize(width: 480, height: 960), backingScale: 1)
    try mark("z.tack", revision: 1, [line(markM, on: "board", from: [1, 15], to: [8, 15])], in: folder)
    _ = try showUntil(Revision(2))
    let original = settle(&overlay, camera: camera, viewport: view).draws.map(\.key)
    let shownM = try #require(overlay.displayed)
    #expect(original.map(\.cell) == [MarkCell(column: 0, row: 0), MarkCell(column: 0, row: 1)])

    // N runs to x 140,000, which at 32x is 4,480,000 px from the upper tile's corner.
    try mark("z.tack", revision: 2, [line(markN, on: "board", from: [0, 10], to: [140_000, 10])], in: folder)
    #expect(try showUntil(Revision(3)).map(layOutFits) == [nil])
    _ = overlay.plan(camera: camera, viewport: view)
    let requests = overlay.takeRequests(limit: .max)
    #expect(requests.map(\.origin) == [ScenePoint(x: -0.5, y: -0.5), ScenePoint(x: -0.5, y: 14.5)])
    #expect(requests.map { $0.marks.map(\.id.rawValue) } == [[markM, markN], [markM, markN]])

    // The lower tile first: N's ink box ends at (10 - 14.5) x 32 + 2 x 32 = -80 px, above it, so the
    // painter leaves N out and the tile is painted.
    let keptLower = overlay.prepared(requests[1].key, paint(requests[1]))
    #expect(keptLower)
    #expect(settle(&overlay, camera: camera, viewport: view).draws.map(\.key) == original)
    // The upper tile: the painter refuses N.
    let refusal = paint(requests[0])
    guard case .failure(let error) = refusal, case .markTooLarge(let id, let field, _) = error else {
        Issue.record("the painter took the upper tile: \(refusal)")
        return
    }
    #expect(id.rawValue == markN)
    #expect(field == "to")
    let keptUpper = overlay.prepared(requests[0].key, refusal)
    #expect(keptUpper)
    let refused = settle(&overlay, camera: camera, viewport: view)
    #expect(overlay.pending?.revision == Revision(3))
    #expect(overlay.displayed?.revision == Revision(2))
    #expect(overlay.displayed?.number == shownM.number)
    #expect(refused.draws.map(\.key) == original)
    #expect(overlay.problems == [error])

    // With a board problem and five images failed, the mark still has a line of the three shown.
    let failed = (1...5).map { TackError.imageNotFound(path: "/missing-\($0).png") }
    let lines = problemLines(board: .olderRevision(file: "board.json", shown: Revision(3), found: Revision(1)), marks: overlay.problems, images: failed, shown: 3)
    #expect(lines.count == 4)
    #expect(lines[1].contains(markN))
    #expect(lines[3] == "and 4 more")

    // The view moves to columns 1 and 2 and down by a quarter cell: it shows scene x 15 to 45 and y 3.75
    // to 33.75, its centre (30, 18.75) on the line between cells 1,1 and 2,1. Those two are nearest,
    // ahead of 1,0 and 2,0, where the painter refuses N again. Each generation wants six tiles; ten are
    // painted, and the GPU does not finish the frame that uploads them.
    let wide = Viewport(size: ViewSize(width: 960, height: 960), backingScale: 1)
    let moved = Camera(scale: 32, offset: DevicePoint(x: -480, y: -120))
    _ = overlay.plan(camera: moved, viewport: wide)
    let wanted = overlay.takeRequests(limit: .max)
    #expect(wanted.prefix(4).map(\.key.cell) == [
        MarkCell(column: 1, row: 1), MarkCell(column: 2, row: 1), MarkCell(column: 1, row: 0), MarkCell(column: 2, row: 0),
    ])
    #expect(wanted.count == 12)
    for request in wanted {
        let kept = overlay.prepared(request.key, paint(request))
        #expect(kept)
    }
    let uploaded = overlay.upload(while: { _ in true }) { $0 }
    #expect(uploaded.count == 10)
    overlay.uploadsCompleted(uploaded, failure: "the GPU lost the device")
    let failing = overlay.plan(camera: moved, viewport: wide)
    #expect(overlay.pending?.revision == Revision(3))
    #expect(overlay.displayed?.number == shownM.number)
    // No cell here has a tile of revision 2 at any scale, so the frame draws no marks.
    #expect(failing.draws.isEmpty)
    // The refusal comes first, once, then the ten tiles that failed to upload, the nearest first.
    #expect(overlay.problems.first == error)
    #expect(overlay.problems.dropFirst().map(\.code) == Array(repeating: "upload-failed", count: 10))
    let mixed = problemLines(board: .olderRevision(file: "board.json", shown: Revision(3), found: Revision(1)), marks: overlay.problems, images: [], shown: 3)
    #expect(mixed == [
        lines[0],
        lines[1],
        "upload-failed: the GPU did not finish copying marks of revision 3, cell 1,1 at 32.0x to a texture: the GPU lost the device",
        "and 9 more",
    ])
}

@Test("A set of marks that cannot be shown, panned across many cells, keeps only the tiles the window has room for: the least recently needed go, the new set's included, and are painted again when the view returns")
func pendingTilesLeaveTheCache() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "p.tack", in: folder).status == 0)
    // Nine images 16,384 wide in one row, as in the test above: N is refused in every upper tile here.
    let images = try (1...9).map { index in
        let name = "wide-\(index).png"
        try writeImage(folder.path(name), width: 16_384, height: 60, shade: index)
        return name
    }
    #expect(try tack(["add", "p.tack", "-c", "9"] + images, in: folder).status == 0)
    let board = folder.path("p.tack")
    // At 32x a 480 x 960 view shows one column of two cells, 15 scene pixels each.
    let view = Viewport(size: ViewSize(width: 480, height: 960), backingScale: 1)
    func camera(atColumn column: Int) -> Camera {
        Camera(scale: 32, offset: DevicePoint(x: Double(-480 * column), y: 0))
    }
    var overlay = TestOverlay()
    try mark("p.tack", revision: 1, [line(markM, on: "board", from: [1, 15], to: [8, 15])], in: folder)
    _ = overlay.accept(try readSnapshot(board), fit: true)
    settle(&overlay, camera: camera(atColumn: 0), viewport: view)
    let shownM = try #require(overlay.displayed).number
    try mark("p.tack", revision: 2, [line(markN, on: "board", from: [0, 10], to: [140_000, 10])], in: folder)
    #expect(layOutFits(overlay.accept(try readSnapshot(board), fit: false)) == nil)
    let pendingN = try #require(overlay.pending).number

    // Each column paints three tiles: both of M's and the lower one of N's, whose upper one is refused.
    for column in 0..<200 {
        settle(&overlay, camera: camera(atColumn: column), viewport: view)
    }
    #expect(overlay.displayed?.number == shownM)
    #expect(overlay.pending?.number == pendingN)

    // A 480 x 960 view has room for 2 x (480 / 240 + 2) x (960 / 240 + 2) = 48 tiles: the 16 columns
    // seen last. Going back, those ask for nothing, and the column before them asks for its three again.
    var asked: [Int: [MarkTileKey]] = [:]
    for column in stride(from: 198, through: 183, by: -1) {
        _ = overlay.plan(camera: camera(atColumn: column), viewport: view)
        asked[column] = overlay.takeRequests(limit: .max).map(\.key)
    }
    for column in 184...198 {
        #expect(asked[column] == [], "column \(column)")
    }
    let scale = MarkScale(covering: 32)
    #expect(asked[183] == [
        MarkTileKey(generation: pendingN, scale: scale, cell: MarkCell(column: 183, row: 1)),
        MarkTileKey(generation: shownM, scale: scale, cell: MarkCell(column: 183, row: 0)),
        MarkTileKey(generation: shownM, scale: scale, cell: MarkCell(column: 183, row: 1)),
    ])
}

@Test("Tiles painted while no frame has time to upload them leave the cache as uploaded ones do: past the window's room the least recently needed go without an upload, and are painted again when the view returns; a tile still being painted, one uploaded in a frame that has not ended and a painted one the frame needs all stay")
func paintedTilesLeaveTheCache() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "s.tack", in: folder).status == 0)
    try writeImage(folder.path("wide.png"), width: 16_384, height: 60)
    #expect(try tack("add", "s.tack", "wide.png", in: folder).status == 0)
    try mark("s.tack", revision: 1, [line(markM, on: "board", from: [1, 15], to: [8, 15])], in: folder)
    // At 32x a 480 x 960 view shows one column of two cells, 15 scene pixels each.
    let view = Viewport(size: ViewSize(width: 480, height: 960), backingScale: 1)
    func camera(atColumn column: Int) -> Camera {
        Camera(scale: 32, offset: DevicePoint(x: Double(-480 * column), y: 0))
    }
    var overlay = TestOverlay()
    _ = overlay.accept(try readSnapshot(folder.path("s.tack")), fit: true)
    settle(&overlay, camera: camera(atColumn: 0), viewport: view)
    let shown = try #require(overlay.displayed).number
    func keys(ofColumn column: Int) -> [MarkTileKey] {
        [0, 1].map { MarkTileKey(generation: shown, scale: MarkScale(covering: 32), cell: MarkCell(column: column, row: $0)) }
    }

    // The view pans over columns 1 to 30. Each column's two tiles are painted, and no frame takes one.
    for column in 1...30 {
        _ = overlay.plan(camera: camera(atColumn: column), viewport: view)
        for request in overlay.takeRequests(limit: .max) {
            let kept = overlay.prepared(request.key, paint(request))
            #expect(kept)
        }
        #expect(overlay.upload(while: { _ in false }) { $0 } == [], "column \(column)")
    }

    // The window lets go of the least recently needed tiles whether a frame uploaded them or not. In a
    // copy of it a frame uploads column 30's two alone, and column 31's two are painted: 50 tiles.
    // Column 7's, painted and never uploaded, go; column 30's, uploaded and needed later, stay.
    do {
        var mixed = overlay
        _ = mixed.plan(camera: camera(atColumn: 30), viewport: view)
        let recent = mixed.upload(while: { $0.cell.column == 30 }) { $0 }
        #expect(recent == keys(ofColumn: 30))
        mixed.uploadsCompleted(recent, failure: nil)
        _ = mixed.plan(camera: camera(atColumn: 31), viewport: view)
        for request in mixed.takeRequests(limit: .max) {
            let kept = mixed.prepared(request.key, paint(request))
            #expect(kept)
        }
        _ = mixed.plan(camera: camera(atColumn: 31), viewport: view)
        let returned = mixed.plan(camera: camera(atColumn: 30), viewport: view)
        #expect(returned.draws.map(\.key) == keys(ofColumn: 30))
        _ = mixed.plan(camera: camera(atColumn: 7), viewport: view)
        #expect(mixed.takeRequests(limit: .max).map(\.key) == keys(ofColumn: 7))
    }

    // A 480 x 960 view has room for 48 tiles: the 24 columns seen last. A frame with time for every
    // tile uploads those and no other, the two it needs first.
    _ = overlay.plan(camera: camera(atColumn: 30), viewport: view)
    let uploaded = overlay.upload(while: { _ in true }) { $0 }
    #expect(uploaded.prefix(2) == keys(ofColumn: 30)[...])
    #expect(uploaded.count == 48)
    #expect(Set(uploaded.dropFirst(2)) == Set((7...29).flatMap(keys(ofColumn:))))

    // A copy of the window moves on while those 48 are in their frame. Column 31's two tiles are being
    // painted when the view reaches column 32: 50 tiles, and the window lets go of none.
    do {
        var held = overlay
        _ = held.plan(camera: camera(atColumn: 31), viewport: view)
        let painting = held.takeRequests(limit: .max)
        #expect(painting.map(\.key) == keys(ofColumn: 31))
        _ = held.plan(camera: camera(atColumn: 32), viewport: view)
        for request in painting {
            let kept = held.prepared(request.key, paint(request))
            #expect(kept, "\(request.key)")
        }
        // Back at column 31, its two painted tiles are the ones the frame needs: they stay and upload.
        _ = held.plan(camera: camera(atColumn: 31), viewport: view)
        #expect(held.upload(while: { _ in true }) { $0 } == keys(ofColumn: 31))
        // The frame of the 48 ends. Column 7's tiles, the least recently needed, were kept through it.
        held.uploadsCompleted(uploaded, failure: nil)
        let oldest = held.plan(camera: camera(atColumn: 7), viewport: view)
        #expect(oldest.draws.map(\.key) == keys(ofColumn: 7))
        #expect(held.takeRequests(limit: .max).map(\.key) == [])
    }
    overlay.uploadsCompleted(uploaded, failure: nil)

    // Going back, column 7 draws its tiles and asks for nothing; column 6 asks for its two again.
    let kept = overlay.plan(camera: camera(atColumn: 7), viewport: view)
    #expect(kept.draws.map(\.key) == keys(ofColumn: 7))
    #expect(overlay.takeRequests(limit: .max).map(\.key) == [])
    _ = overlay.plan(camera: camera(atColumn: 6), viewport: view)
    #expect(overlay.takeRequests(limit: .max).map(\.key) == keys(ofColumn: 6))
}
