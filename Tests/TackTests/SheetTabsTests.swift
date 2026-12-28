import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// A board with the image a.png, 200 x 100 pixels, labelled A, on Sheet 1, and what its window shows of it.
private struct SheetWindow {
    let folder: TemporaryFolder
    let board: String
    var status = BoardStatus()

    init() throws {
        folder = try TemporaryFolder()
        board = folder.path("w.tack")
        try writeImage(folder.path("a.png"), width: 200, height: 100)
        try run("new", "w.tack")
        try run("add", "w.tack", "a.png=A")
    }

    /// Runs tack with `arguments`, which must succeed.
    func run(_ arguments: String...) throws {
        let result = try tack(arguments, in: folder)
        try #require(result.status == 0, "\(arguments): \(result.stderr)")
    }

    /// Reads the board as the window's watcher does.
    mutating func read() throws -> BoardStatus.Update {
        status.apply(.success(try readSnapshot(board)))
    }

    /// The id of the sheet named `name`.
    func sheet(_ name: String) throws -> SheetID {
        try #require(status.board?.sheets.first { $0.name.rawValue == name }).id
    }

    /// Each tab's name, with > before the one shown and * after one with a dot.
    var tabs: [String] {
        status.tabs.map { ($0.isShown ? ">" : "") + $0.name.rawValue + ($0.hasChanges ? "*" : "") }
    }

    /// Puts a line on the panel labelled A of the sheet named `sheet`.
    func mark(_ sheet: String) throws {
        let line: [String: Any] = ["op": "create", "type": "line", "on": ["label": "A"], "from": [1, 1], "to": [20, 20]]
        let revision = try BoardFolder.open(at: URL(filePath: board)).read().revision.value
        try JSONSerialization.data(withJSONObject: ["revision": revision, "ops": [line]] as [String: Any])
            .write(to: folder.url.appending(path: "batch.json"))
        try run("mark", "w.tack", "--sheet", sheet, "batch.json")
    }

    /// Puts a line from `from` to `to` on the sheet named `sheet` itself.
    func ink(_ sheet: String, from: [Double], to: [Double]) throws {
        let line: [String: Any] = ["op": "create", "type": "line", "on": "board", "from": from, "to": to]
        let revision = try BoardFolder.open(at: URL(filePath: board)).read().revision.value
        try JSONSerialization.data(withJSONObject: ["revision": revision, "ops": [line]] as [String: Any])
            .write(to: folder.url.appending(path: "ink.json"))
        try run("mark", "w.tack", "--sheet", sheet, "ink.json")
    }

    /// Takes every picture off the sheet `id`, but for the first `count`, as the window of another program would. Gives them.
    func take(from id: SheetID, leaving count: Int = 0) throws -> SheetPieces {
        let folder = try BoardFolder.open(at: URL(filePath: board))
        let sheet = try #require(try folder.read().sheets.first { $0.id == id })
        let pieces = try #require(SheetPieces(Set(sheet.rounds.flatMap(\.panels).map(\.id).dropFirst(count)), of: sheet))
        _ = try folder.make(.taking(pieces))
        return pieces
    }

    /// Replaces board.json with what `change` makes of its sheets, one revision up, as a program that writes it
    /// itself would.
    func rewrite(_ change: ([[String: Any]]) -> [[String: Any]]) throws {
        let file = board + "/board.json"
        var document = try #require(try JSONSerialization.jsonObject(with: fileBytes(file)) as? [String: Any])
        document["revision"] = try #require(document["revision"] as? Int) + 1
        document["sheets"] = change(try #require(document["sheets"] as? [[String: Any]]))
        try JSONSerialization.data(withJSONObject: document).write(to: URL(filePath: file))
    }
}

/// A view 1000 x 700 points on a screen of 2 device pixels per point.
private let window = Viewport(size: ViewSize(width: 1000, height: 700), backingScale: 2)

/// The view with the scene point `x`, `y` at its centre, at `scale` device pixels per scene pixel.
private func view(_ scale: Double, _ x: Double, _ y: Double) -> SheetView {
    SheetView(of: Camera(scale: scale, keeping: ScenePoint(x: x, y: y), at: DevicePoint(x: 1000, y: 700)), in: window)
}

extension SheetEditing.Commit {
    /// The change to write, or nil.
    var change: SheetChange? {
        guard case .write(let change) = self else { return nil }
        return change
    }
}

extension SheetWindow {
    /// The name, the rounds and the board's revision of each sheet on disk.
    fileprivate func onDisk() throws -> [String] {
        let board = try BoardFolder.open(at: URL(filePath: board)).read()
        return board.sheets.map { "\($0.name) \($0.rounds.count) at \(board.revision)" }
    }
}

@Test("A name typed while an agent adds images to another sheet is written when it is committed, beside what the agent added")
func nameIsWrittenBesideAnAgentsAdd() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    _ = try w.read()
    var editing = SheetEditing()
    editing.begin(try w.sheet("Sheet 1"), in: w.status)
    editing.type("Plan")
    try w.run("add", "w.tack", "--sheet", "Step 2", "a.png=B")

    /// The name of a PNG asked for now.
    func pictureName() throws -> String {
        BoardPicture.name(of: try #require(editing.picturedSheet(of: w.status)), on: URL(filePath: w.board))
    }
    let change = try #require(editing.commit(leaving: false).change)
    #expect(editing.commit(leaving: false) == .nothing)
    #expect(try pictureName() == "w Sheet 1.png")
    let outcome = change.perform(on: URL(filePath: w.board))
    #expect(try w.onDisk() == ["Plan 1 at 4", "Step 2 2 at 4"])
    editing.ended(change, outcome, in: w.status)
    #expect(editing.field == nil)
    // Its tab, and a PNG of it, have the name before a reading brings it, and the board's own from then on.
    #expect(w.tabs == [">Sheet 1", "Step 2"])
    #expect(editing.tabs(of: w.status).map(\.name.rawValue) == ["Plan", "Step 2"])
    #expect(try pictureName() == "w Plan.png")
    _ = try w.read()
    #expect(editing.read(w.status) == nil)
    try w.rewrite { sheets in [sheets[0].merging(["name": "Theirs"]) { $1 }, sheets[1]] }
    _ = try w.read()
    #expect(editing.tabs(of: w.status).map(\.name.rawValue) == ["Theirs", "Step 2"])
    #expect(try pictureName() == "w Theirs.png")
}

@Test("What is typed on after Return, while the name typed before is written, stays typed, and the next Return writes it in that one's place; the focus leaving the field meanwhile has it written next, or refused when no sheet can have it; Escape gives it up, and the first name refused ends what was left")
func whatIsTypedDuringAWriteIsKept() throws {
    var w = try SheetWindow()
    _ = try w.read()
    let url = URL(filePath: w.board), plan = try #require(SheetName("Plan"))
    var editing = SheetEditing()
    editing.begin(.initial, in: w.status)
    editing.type("Plan")
    let change = try #require(editing.commit(leaving: false).change)
    editing.type("Plan B")
    #expect(editing.commit(leaving: false) == .nothing)
    var (left, givenUp, emptied) = (editing, editing, editing)
    let rest = left.commit(leaving: true).change
    #expect(left.commit(leaving: true) == .nothing)
    givenUp.cancel()
    emptied.type(" ")
    #expect(emptied.commit(leaving: true) == .refused(.notRenamed(plan, to: " ", .failed(.invalidSheetName(" ")))))

    var refused = left
    refused.ended(change, .failure(.failed(.duplicateSheet(plan, board: w.board))), in: w.status)
    refused.begin(.initial, in: w.status)
    #expect(refused.field?.text == "Sheet 1")

    let outcome = change.perform(on: url)
    #expect(try w.onDisk() == ["Plan 1 at 2"])
    editing.ended(change, outcome, in: w.status)
    #expect(editing.field?.text == "Plan B")
    #expect(editing.tabs(of: w.status).map(\.name.rawValue) == ["Plan"])
    for var one in [givenUp, emptied] {
        one.ended(change, outcome, in: w.status)
        one.begin(.initial, in: w.status)
        #expect(one.field?.text == "Plan")
    }
    left.ended(change, outcome, in: w.status)
    #expect(left.field == nil)
    #expect(left.tabs(of: w.status).map(\.name.rawValue) == ["Plan B"])

    let next = try #require(rest)
    #expect(editing.commit(leaving: false) == .write(next))
    let second = next.perform(on: url)
    #expect(try w.onDisk() == ["Plan B 1 at 3"])
    for var one in [editing, left] {
        one.ended(next, second, in: w.status)
        one.begin(.initial, in: w.status)
        #expect(one.field?.text == "Plan B")
    }
}

@Test("A name an agent gave a sheet while another was typed for it stays: the window has read it, and what is typed is still refused; Escape then leaves the agent's name, and committed once more the name typed takes its place")
func nameAnAgentGaveIsNotOverwritten() throws {
    var w = try SheetWindow()
    _ = try w.read()
    let id = try w.sheet("Sheet 1"), url = URL(filePath: w.board)
    func name(_ text: String) throws -> SheetName { try #require(SheetName(text)) }
    var editing = SheetEditing()
    editing.begin(id, in: w.status)
    editing.type("Mine")
    _ = try BoardFolder.open(at: url).renameSheet(id, from: .initial, to: try name("Theirs"))
    _ = try w.read()
    #expect(editing.read(w.status) == nil)
    #expect(w.tabs == [">Theirs"])

    let change = try #require(editing.commit(leaving: false).change)
    let outcome = change.perform(on: url)
    #expect(outcome == .failure(.failed(.sheetRenamed(from: .initial, found: try name("Theirs"), board: w.board))))
    #expect(try w.onDisk() == ["Theirs 1 at 2"])
    editing.ended(change, outcome, in: w.status)
    #expect(editing.field?.text == "Mine")

    var givenUp = editing
    givenUp.cancel()
    #expect(givenUp.field == nil)
    #expect(givenUp.tabs(of: w.status).map(\.name.rawValue) == ["Theirs"])

    #expect(try #require(editing.commit(leaving: true).change).perform(on: url) == .success(
        WrittenSheet(id: id, name: try name("Mine"), revision: Revision(3), folder: try #require(w.status.shown).folderID)))
    #expect(try w.onDisk() == ["Mine 1 at 3"])
}

@Test("What is typed for a sheet stays as it is through readings of its board, good and failed, also one that brings the sheet another name; a reading of another board ends it, though that one's sheet has the same id and name, and the window says so, as it does when the sheet is gone")
func readingsLeaveWhatIsTyped() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    _ = try w.read()
    let second = try w.sheet("Step 2")
    var editing = SheetEditing()
    editing.begin(.initial, in: w.status)
    for text in ["P", "Pl", "Pla"] { editing.type(text) }

    try w.rewrite { sheets in [sheets[0].merging(["name": "Theirs"]) { $1 }, sheets[1]] }
    _ = try w.read()
    #expect(editing.read(w.status) == nil)
    #expect(editing.field?.text == "Pla")
    #expect(w.status.apply(.failure(.boardNotFound(path: w.board))) == .problemChanged)
    #expect(editing.read(w.status) == nil)
    #expect(editing.field?.text == "Pla")

    var onSecond = SheetEditing()
    onSecond.begin(second, in: w.status)
    onSecond.type("Final")
    try w.rewrite { [$0[0]] }
    _ = try w.read()
    #expect(onSecond.read(w.status)?.message == "Couldn’t rename ‘Step 2’ to ‘Final’. It is no longer on the board.")
    #expect(onSecond.field == nil)
    #expect(editing.read(w.status) == nil)

    try FileManager.default.moveItem(atPath: w.board, toPath: w.folder.path("aside.tack"))
    try w.run("new", "w.tack")
    _ = try w.read()
    #expect(editing.read(w.status)?.message == "Couldn’t rename ‘Sheet 1’ to ‘Pla’. Another board is at its path now.")
    #expect(editing.field == nil)
}

/// What the window of `SheetWindow` hears of a sheet its plus makes, in one of the two orders it can come in.
private enum NewSheetNews: CaseIterable {
    case readFirst, writtenFirst
}

@Test("The window goes to the sheet the plus made once it is written and read, whichever comes first, and once; it stays where it is when a tab was chosen since, also one chosen and left again, or the window answered a request for a sheet", arguments: NewSheetNews.allCases)
fileprivate func newSheetIsShownUnlessAnotherWasChosen(news: NewSheetNews) throws {
    /// The sheet a window with two sheets, on the first, goes to when its plus was pressed and then `meanwhile` happened,
    /// or "stays", and then its tabs.
    func shown(after meanwhile: (inout SheetWindow, inout SheetMemory, inout SheetEditing) throws -> Void) throws -> [String] {
        var w = try SheetWindow()
        try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
        let suite = w.folder.path("defaults"), url = URL(filePath: w.board)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
        var editing = SheetEditing()
        _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
        let asked = editing.makeSheet(in: w.status, answered: memory.answered)
        let change = try #require(asked)
        try meanwhile(&w, &memory, &editing)

        let outcome = change.perform(on: url)
        func hear(_ news: NewSheetNews) throws {
            switch news {
            case .readFirst: _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
            case .writtenFirst: editing.ended(change, outcome, in: w.status)
            }
        }
        try hear(news)
        #expect(editing.takeNewSheet(in: w.status, answered: memory.answered) == nil)
        try hear(news == .readFirst ? .writtenFirst : .readFirst)
        let goesTo = editing.takeNewSheet(in: w.status, answered: memory.answered)
        #expect(editing.takeNewSheet(in: w.status, answered: memory.answered) == nil)
        return [w.status.tabs.first { $0.id == goesTo }?.name.rawValue ?? "stays"] + w.tabs
    }
    /// Chooses the sheet `name` as a click on its tab does.
    func choose(_ name: String, _ w: inout SheetWindow, _ memory: inout SheetMemory, _ editing: inout SheetEditing) throws {
        editing.choose()
        _ = memory.choose(try w.sheet(name), in: &w.status, leaving: { nil })
    }

    #expect(try shown { _, _, _ in } == ["Sheet 2", ">Sheet 1", "Step 2", "Sheet 2*"])
    #expect(try shown { try choose("Step 2", &$0, &$1, &$2) } == ["stays", "Sheet 1", ">Step 2", "Sheet 2*"])
    #expect(try shown {
        try choose("Step 2", &$0, &$1, &$2)
        try choose("Sheet 1", &$0, &$1, &$2)
    } == ["stays", ">Sheet 1", "Step 2", "Sheet 2*"])
    #expect(try shown { try choose("Sheet 1", &$0, &$1, &$2) } == ["stays", ">Sheet 1", "Step 2", "Sheet 2*"])
    #expect(try shown { w, memory, _ in
        let asked = try #require(SheetDefaults(ofBoardAt: URL(filePath: w.board)))
        try asked.ask(for: try w.sheet("Step 2"), in: w.folder.path("defaults"))
        memory.askAgain()
        _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    } == ["stays", "Sheet 1", ">Step 2", "Sheet 2*"])
}

@Test("A sheet made and a name typed in the window of one board change nothing on another board put at its path, whose first sheet has the same id and name")
func changesReachNoOtherBoard() throws {
    var w = try SheetWindow()
    _ = try w.read()
    var editing = SheetEditing()
    let asked = editing.makeSheet(in: w.status, answered: 0)
    let making = try #require(asked)
    editing.begin(.initial, in: w.status)
    editing.type("Plan")
    let naming = try #require(editing.commit(leaving: false).change)
    try FileManager.default.moveItem(atPath: w.board, toPath: w.folder.path("aside.tack"))
    try w.run("new", "w.tack")
    for change in [making, naming] {
        #expect(change.perform(on: URL(filePath: w.board)) == .failure(.anotherBoard))
    }
    #expect(try w.onDisk() == ["Sheet 1 0 at 0"])
}

@Test("A write to a sheet not shown keeps the sheet on screen and puts a dot on the other's tab, which showing it takes away; a sheet shown for the first time is fitted and one shown again comes back where it was left")
func hiddenSheetsGetDots() throws {
    var w = try SheetWindow()
    #expect(try w.read() == .board(fit: true))
    #expect(w.tabs == [">Sheet 1"])

    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    #expect(try w.read() == .sheetKept)
    #expect(w.tabs == [">Sheet 1", "Step 2*"])
    let (first, second) = (try w.sheet("Sheet 1"), try w.sheet("Step 2"))

    #expect(w.status.select(second, leaving: view(3, 40, 60)) == .board(fit: true))
    #expect(w.tabs == ["Sheet 1", ">Step 2"])
    #expect(w.status.shownSheet?.id == second)
    #expect(w.status.select(second, leaving: view(1, 0, 0)) == .unchanged)

    // The sheet on screen follows its own marks and takes no dot from them.
    try w.mark("Step 2")
    #expect(try w.read() == .board(fit: false))
    #expect(w.tabs == ["Sheet 1", ">Step 2"])

    #expect(w.status.select(first, leaving: view(1, 100, 74)) == .back(to: view(3, 40, 60)))
    try w.mark("Step 2")
    #expect(try w.read() == .sheetKept)
    #expect(w.tabs == [">Sheet 1", "Step 2*"])
    #expect(w.status.board?.revision == Revision(4))
    // Read again, the same board changes nothing.
    #expect(try w.read() == .unchanged)
    #expect(w.tabs == [">Sheet 1", "Step 2*"])
    #expect(w.status.select(second, leaving: view(0.5, 7, 8)) == .back(to: view(1, 100, 74)))
    #expect(w.tabs == ["Sheet 1", ">Step 2"])
}

@Test("New pictures wait for the window to be free, fit even a sheet seen before and leave the other view where it was")
func picturesBringTheirSheet() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "B", "a.png=A")
    let suite = w.folder.path("defaults")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let memory = SheetMemory(ofBoardAt: URL(filePath: w.board), isTemporary: false, in: defaults)
    _ = try w.read()
    #expect(!w.status.hasNewPictures)
    let b = try w.sheet("B")
    _ = w.status.select(b, leaving: nil)
    _ = w.status.select(.initial, leaving: view(4, 12, 30))
    try w.run("add", "w.tack", "--sheet", "B", "a.png=B")
    #expect(try w.read() == .sheetKept)
    #expect(memory.followPictures(in: &w.status, staying: true, leaving: { nil }) == .unchanged)
    #expect(w.tabs == [">Sheet 1", "B*"])
    #expect(memory.followPictures(in: &w.status, staying: false, leaving: { view(3, 40, 60) }) == .board(fit: true))
    #expect(w.tabs == ["Sheet 1", ">B"])
    #expect(memory.lastShown == b)
    #expect(w.status.select(.initial, leaving: nil) == .back(to: view(3, 40, 60)))
    #expect(!w.status.hasNewPictures)
}

@Test("A name alone leaves no dot. A mark, a label, a move and a deletion leave dots but bring no sheet")
func changesWithoutNewPictures() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "B", "a.png=A")
    try w.run("add", "w.tack", "--new-sheet", "C", "a.png=A")
    _ = try w.read()
    try w.rewrite { [$0[0], $0[1], $0[2].merging(["name": "D"]) { $1 }] }
    _ = try w.read()
    #expect(w.tabs == [">Sheet 1", "B", "D"])
    #expect(!w.status.hasNewPictures)
    try w.mark("B")
    _ = try w.read()
    #expect(w.tabs == [">Sheet 1", "B*", "D"])
    #expect(!w.status.hasNewPictures)
    try w.rewrite { sheets in
        var changed = sheets
        var rounds = sheets[2]["rounds"] as! [[String: Any]]
        var panels = rounds[0]["panels"] as! [[String: Any]]
        panels[0]["label"] = "Changed"
        rounds[0]["panels"] = panels
        changed[2]["rounds"] = rounds
        return changed
    }
    _ = try w.read()
    #expect(w.tabs == [">Sheet 1", "B*", "D*"])
    #expect(!w.status.hasNewPictures)
    let b = try w.sheet("B"), d = try w.sheet("D")
    _ = w.status.select(b, leaving: nil)
    _ = w.status.select(d, leaving: nil)
    _ = w.status.select(.initial, leaving: nil)
    try w.rewrite { sheets in
        var changed = sheets
        changed[1]["rounds"] = (sheets[1]["rounds"] as! [Any]) + (sheets[2]["rounds"] as! [Any])
        changed[2]["rounds"] = [Any]()
        return changed
    }
    _ = try w.read()
    #expect(w.tabs == [">Sheet 1", "B*", "D*"])
    #expect(!w.status.hasNewPictures)
    _ = w.status.select(b, leaving: nil)
    _ = w.status.select(.initial, leaving: nil)
    _ = try w.take(from: b, leaving: 1)
    _ = try w.read()
    #expect(w.tabs == [">Sheet 1", "B*", "D*"])
    #expect(!w.status.hasNewPictures)
}

@Test("The last sheet in board order wins one reading. Later pictures take its place until they or their sheet go")
func lastSheetWithPictures() throws {
    var w = try SheetWindow()
    _ = try w.read()
    try w.run("add", "w.tack", "--new-sheet", "B", "a.png=A")
    try w.run("add", "w.tack", "--new-sheet", "C", "a.png=A")
    try w.run("add", "w.tack", "--sheet", "B", "a.png=B")
    _ = try w.read()
    let b = try w.sheet("B"), c = try w.sheet("C")
    var both = w.status
    #expect(both.followPictures(leaving: { nil }) == .board(fit: true))
    #expect(both.shownSheet?.id == c)
    try w.run("add", "w.tack", "--sheet", "B", "a.png=C")
    _ = try w.read()
    var later = w.status
    #expect(later.followPictures(leaving: { nil }) == .board(fit: true))
    #expect(later.shownSheet?.id == b)
    _ = try w.take(from: w.sheet("B"), leaving: 2)
    _ = try w.read()
    #expect(!w.status.hasNewPictures)
    try w.run("add", "w.tack", "--sheet", "C", "a.png=B")
    _ = try w.read()
    #expect(w.status.hasNewPictures)
    try w.rewrite { [$0[0], $0[1]] }
    _ = try w.read()
    #expect(!w.status.hasNewPictures)
}

@Test("Choosing even the current tab or asking for another sheet ends the wait for pictures")
func choiceBeforePictures() throws {
    var w = try SheetWindow()
    let suite = w.folder.path("defaults"), board = URL(filePath: w.board)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: board, isTemporary: false, in: defaults)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    try w.run("add", "w.tack", "--new-sheet", "B", "a.png=A")
    _ = try w.read()
    #expect(w.status.hasNewPictures)
    #expect(memory.choose(.initial, in: &w.status, leaving: { nil }) == .unchanged)
    #expect(!w.status.hasNewPictures)
    try w.run("add", "w.tack", "--new-sheet", "C", "a.png=A")
    try #require(SheetDefaults(ofBoardAt: board)).ask(for: w.sheet("B"), in: suite)
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", ">B", "C*"])
    #expect(!w.status.hasNewPictures)
    #expect(memory.answered == 1)
}

@Test("A drop finished on another tab and a deletion undone there bring no sheet, whichever comes first", arguments: [false, true])
func ownPicturesStayBehind(readFirst: Bool) throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "B", "a.png=A", "a.png=B")
    _ = try w.read()
    let b = try w.sheet("B"), folder = try #require(w.status.shown?.folderID)
    let board = URL(filePath: w.board), window = WindowID()
    _ = w.status.select(b, leaving: nil)
    let drop = Drop([ImportRequest(source: w.folder.url.appending(path: "a.png"), label: nil)], on: b)
    let write = RoundWrite(drop, in: folder, on: board, in: window)
    w.status.adding(write)
    _ = w.status.select(.initial, leaving: nil)
    let result = write.perform()
    if readFirst { _ = try w.read() }
    var editing = BoardEditing()
    editing.added(result.outcome, in: folder, status: w.status)
    if !readFirst { _ = try w.read() }
    #expect(w.tabs == [">Sheet 1", "B*"])
    #expect(!w.status.hasNewPictures)
    let sheet = try #require(w.status.board?.sheets[1])
    #expect(sheet.rounds.map { $0.panels.count } == [2, 1])
    let picture = try #require(sheet.rounds.first?.panels.last?.id)
    let pieces = try #require(SheetPieces([picture], of: sheet))
    _ = try BoardFolder.open(at: board).make(.taking(pieces))
    _ = try w.read()
    var history = EditHistory()
    history.record(.taking(pieces), before: .init(.picture(picture)), after: .init(), in: folder)
    let entry = try #require(history.next(.undo))
    let undo = EditWrite(BoardEdit(kind: .step(.undo, entry), folder: folder), on: board, in: window)
    w.status.writing(undo)
    let written = try undo.perform().outcome.get()
    if readFirst { _ = try w.read() }
    let update = w.status.take(written)
    w.status.finishRestoring()
    #expect(update == (readFirst ? .unchanged : .sheetKept))
    if !readFirst { _ = try w.read() }
    #expect(w.tabs == [">Sheet 1", "B*"])
    #expect(!w.status.hasNewPictures)
}

@Test("A reading with a command and a drop brings the command's sheet, even when the drop's comes last. In bench mode neither comes")
func picturesBesideADrop() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "B", "a.png=A")
    try w.run("add", "w.tack", "--new-sheet", "C", "a.png=A")
    _ = try w.read()
    var bench = BoardStatus(followsPictures: false)
    _ = bench.apply(.success(try readSnapshot(w.board)))
    let c = try w.sheet("C"), folder = try #require(w.status.shown?.folderID)
    let drop = Drop([ImportRequest(source: w.folder.url.appending(path: "a.png"), label: nil)], on: c)
    w.status.adding(drop)
    try w.run("add", "w.tack", "--sheet", "B", "a.png=B")
    let result = RoundWrite(drop, in: folder, on: URL(filePath: w.board), in: WindowID()).perform()
    guard case .added = result.outcome else { Issue.record("Drop failed"); return }
    _ = try w.read()
    _ = bench.apply(.success(try readSnapshot(w.board)))
    #expect(!bench.hasNewPictures)
    #expect(w.status.followPictures(leaving: { nil }) == .board(fit: true))
    #expect(w.tabs == ["Sheet 1", ">B", "C*"])
}

@Test("The sheet shown is summed up by its place among the board's sheets, by the name being written for it, and by whether another one has a dot; before the board is read there is nothing to sum up")
func shownSheetIsSummedUp() throws {
    var w = try SheetWindow()
    for name in ["B", "C", "D"] { try w.run("add", "w.tack", "--new-sheet", name, "a.png=A") }
    try w.rewrite { sheets in [sheets[0].merging(["name": "A"]) { $1 }] + sheets.dropFirst() }
    #expect(BoardStatus.summary(of: w.status.tabs) == nil)
    _ = try w.read()
    let (a, b, d) = (try w.sheet("A"), try w.sheet("B"), try w.sheet("D"))
    _ = w.status.select(b, leaving: nil)
    try w.mark("A")
    try w.mark("D")
    _ = try w.read()
    #expect(w.tabs == ["A*", ">B", "C", "D*"])

    var editing = SheetEditing()
    editing.begin(b, in: w.status)
    editing.type("Plan")
    _ = editing.commit(leaving: false)
    let plan = try #require(SheetName("Plan"))
    #expect(BoardStatus.summary(of: editing.tabs(of: w.status))
        == SheetSummary(id: b, name: plan, position: 2, count: 4, othersHaveChanges: true))
    _ = w.status.select(a, leaving: nil)
    #expect(BoardStatus.summary(of: w.status.tabs)
        == SheetSummary(id: a, name: try #require(SheetName("A")), position: 1, count: 4, othersHaveChanges: true))
    _ = w.status.select(d, leaving: nil)
    #expect(BoardStatus.summary(of: w.status.tabs)
        == SheetSummary(id: d, name: try #require(SheetName("D")), position: 4, count: 4, othersHaveChanges: false))
}

@Test("A sheet with no images is fitted once it has some, on screen or not; a sheet someone made has a dot, one renamed has none, and the first sheet shows when the one on screen is gone")
func emptySheetsAreFittedLater() throws {
    var w = try SheetWindow()
    _ = try w.read()
    let made: [String: Any] = ["id": "s-00000000-0000-4000-8000-000000000002", "name": "Notes", "rounds": [], "marks": []]
    try w.rewrite { $0 + [made] }
    #expect(try w.read() == .sheetKept)
    #expect(w.tabs == [">Sheet 1", "Notes*"])
    let (first, notes) = (try w.sheet("Sheet 1"), try w.sheet("Notes"))

    #expect(w.status.select(notes, leaving: view(2, 10, 10)) == .board(fit: false))
    try w.run("add", "w.tack", "--sheet", "Notes", "a.png=A")
    #expect(try w.read() == .board(fit: true))

    // Emptied, left with nothing on it and filled while another sheet shows, it is fitted again.
    try w.rewrite { [$0[0], made] }
    #expect(try w.read() == .board(fit: false))
    #expect(w.status.select(first, leaving: view(5, 1, 1)) == .back(to: view(2, 10, 10)))
    try w.run("add", "w.tack", "--sheet", "Notes", "a.png=A")
    #expect(try w.read() == .sheetKept)
    #expect(w.status.select(notes, leaving: view(2, 10, 10)) == .board(fit: true))

    // Emptied while another sheet shows, it has nothing to come back to.
    _ = w.status.select(first, leaving: view(5, 1, 1))
    try w.rewrite { [$0[0], made] }
    _ = try w.read()
    #expect(w.status.select(notes, leaving: view(2, 10, 10)) == .board(fit: false))
    _ = w.status.select(first, leaving: nil)

    try w.rewrite { sheets in [sheets[0], sheets[1].merging(["name": "Plans"]) { $1 }] }
    #expect(try w.read() == .sheetKept)
    #expect(w.tabs == [">Sheet 1", "Plans"])

    _ = w.status.select(notes, leaving: view(2, 10, 10))
    try w.rewrite { [$0[0]] }
    #expect(try w.read() == .back(to: view(2, 10, 10)))
    #expect(w.tabs == [">Sheet 1"])
}

@Test("A sheet comes back where it was left when its pictures left some of it, or all, under a line while another sheet showed, though nothing is there where it looks. Left with nothing on it and filled again, it is fitted")
func inkedSheetsComeBackWhereTheyWereLeft() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "X", "a.png=A")
    try writeImage(w.folder.path("small.png"), width: 80, height: 32)
    try w.rewrite { sheets in
        var sheet = sheets[1]
        var rounds = try! #require(sheet["rounds"] as? [[String: Any]])
        let picture = (rounds[0]["panels"] as! [[String: Any]])[0]
        rounds[0]["panels"] = [picture.merging(["width": 80, "height": 32]) { $1 }, picture.merging(["id": PanelID.generate().rawValue]) { $1 }]
        rounds[0]["columns"] = 1
        sheet["rounds"] = rounds
        return [sheets[0], sheet]
    }
    try w.ink("X", from: [1, 1], to: [190, 140])
    _ = try w.read()
    let (y, x) = (SheetID.initial, try w.sheet("X"))
    _ = w.status.select(x, leaving: view(1, 100, 74))
    #expect(w.status.select(y, leaving: view(4, 180, 120)) == .back(to: view(1, 100, 74)))

    // A picture of 80 x 32 is left, under a label band of 48.
    _ = try w.take(from: x, leaving: 1)
    #expect(try w.read() == .sheetKept)
    #expect(w.status.select(x, leaving: view(1, 100, 74)) == .back(to: view(4, 180, 120)))
    #expect(w.status.select(y, leaving: view(4, 180, 120)) == .back(to: view(1, 100, 74)))
    _ = try w.take(from: x)
    #expect(try w.read() == .sheetKept)
    #expect(w.status.select(x, leaving: view(1, 100, 74)) == .back(to: view(4, 180, 120)))
    #expect(w.status.picturedSheet?.id == x && w.status.emptySheet(ofBoardAt: w.board) == nil)
    #expect(w.status.select(y, leaving: view(4, 180, 120)) == .back(to: view(1, 100, 74)))

    try w.rewrite { sheets in [sheets[0], sheets[1].merging(["marks": [Any]()]) { $1 }] }
    _ = try w.read()
    try w.run("add", "w.tack", "--sheet", "X", "a.png=A")
    _ = try w.read()
    #expect(w.status.select(x, leaving: view(1, 100, 74)) == .board(fit: true))
}

@Test("Another folder put at the board's path starts every view and dot over and keeps the sheet on screen when it has one of that id, or shows its first")
func anotherFolderStartsOver() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    try w.run("add", "w.tack", "--new-sheet", "Step 3", "a.png=A")
    _ = try w.read()
    let (first, second) = (try w.sheet("Sheet 1"), try w.sheet("Step 2"))
    _ = w.status.select(second, leaving: view(3, 40, 60))
    try w.run("add", "w.tack", "--sheet", "Step 3", "a.png=B")
    _ = try w.read()
    #expect(w.tabs == ["Sheet 1", ">Step 2", "Step 3*"])
    #expect(w.status.hasNewPictures)

    func replaceFolder(_ make: () throws -> Void) throws {
        try FileManager.default.moveItem(atPath: w.board, toPath: w.folder.path("old-\(UUID()).tack"))
        try make()
    }
    try replaceFolder { try FileManager.default.copyItem(atPath: try #require(listing(w.folder.path("")).first { $0.hasPrefix("old-") }.map(w.folder.path)), toPath: w.board) }
    #expect(try w.read() == .board(fit: true))
    #expect(w.tabs == ["Sheet 1", ">Step 2", "Step 3"])
    #expect(!w.status.hasNewPictures)
    #expect(w.status.select(first, leaving: view(1, 1, 1)) == .board(fit: true))
    _ = w.status.select(second, leaving: view(1, 1, 1))

    try replaceFolder { try w.run("new", "w.tack") }
    #expect(try w.read() == .board(fit: false))
    #expect(w.tabs == [">Sheet 1"])
}

@Test("What is selected stays under all the sheets at once, where Command-A, Delete and Undo do nothing on the board, and when the sheet shown is asked for; with another sheet, and with another board put at the path, nothing is. Escape shuts the open row and leaves the selection, which the next one clears. Text, and what else has the keyboard, keep the keys that select, and Delete deletes nothing there")
func selectionStaysWithItsSheet() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    let suite = w.folder.path("defaults")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let url = URL(filePath: w.board)
    var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    var selection = BoardSelection()
    /// Has the window read its board, asked for again with `sheet` when there is one.
    func read(for sheet: SheetID? = nil) throws {
        if let sheet {
            try #require(SheetDefaults(ofBoardAt: url)).ask(for: sheet, in: suite)
            memory.askAgain()
        }
        _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
        selection.read(w.status.shownSheet, in: w.status.shown?.folderID)
    }
    func action(_ key: BoardKey, _ holder: BoardFocus.Holder = .canvas, isCovered: Bool = false, isRowOpen: Bool = false) -> BoardAction? {
        BoardFocus(holder: holder, isCovered: isCovered, isRowOpen: isRowOpen).action(for: key, on: selection)
    }
    try read()
    let (x, y) = (try w.sheet("Sheet 1"), try w.sheet("Step 2"))
    let a = try #require(w.status.shownSheet?.rounds[0].panels[0]).id
    #expect(action(.selectAll) == .selectAll && action(.repackRound) == nil)
    selection.selectAll()
    #expect(selection.pictures == [a])
    #expect([.canvas, .other, .text].map { action(.repackRound, $0) } == [.repack, .repack, nil] && action(.repackRound, isCovered: true) == nil)
    #expect([.canvas, .other, .text].map { action(.roundFromSelection, $0) } == [.makeRound, .makeRound, nil])
    #expect(action(.roundFromSelection, isCovered: true) == nil)

    #expect([.selectAll, .delete, .undo].map { action($0, isCovered: true) } == [nil, nil, nil])
    let round = try #require(w.status.shownSheet?.rounds[0]).id
    #expect([.canvas, .text, .other, .chip(round)].map { action(.delete, $0) } == [.delete, nil, nil, nil])
    selection.select(round)
    #expect([.canvas, .chip(round)].map { action(.delete, $0) } == [.delete, .delete])
    #expect(action(.repackRound) == .repack && action(.roundFromSelection) == nil)
    selection.selectAll()
    try read(for: x)
    #expect(selection.pictures == [a])
    #expect(action(.escape, isRowOpen: true) == .shutRow)
    #expect(selection.pictures == [a])
    #expect(action(.escape) == .clear)
    #expect([.selectAll, .escape, .space, .arrow(.left, extending: false)].map { action($0, .text, isRowOpen: true) } == [nil, nil, nil, nil])
    #expect([.selectAll, .escape, .space, .arrow(.left, extending: false)].map { action($0, .other) } == [nil, nil, nil, .flip(.left)])

    try read(for: y)
    #expect(w.tabs == ["Sheet 1", ">Step 2"])
    #expect(selection.isEmpty)
    try read(for: x)
    #expect(selection.isEmpty)
    selection.selectAll()
    try FileManager.default.moveItem(atPath: w.board, toPath: w.folder.path("old.tack"))
    try FileManager.default.copyItem(atPath: w.folder.path("old.tack"), toPath: w.board)
    try read()
    #expect(w.status.shownSheet?.rounds[0].panels[0].id == a)
    #expect(selection.isEmpty)
}

@Test("Another sheet on screen is laid out anew, and no mark of the sheet before it is drawn over it, also when the two look alike or one takes the images of the other")
func sheetsShareNoMarks() throws {
    var w = try SheetWindow()
    try w.mark("Sheet 1")
    var overlay = TestOverlay()
    func take(_ update: BoardStatus.Update) throws -> Bool? {
        let sheet = try #require(w.status.shownSheet), snapshot = try #require(w.status.shown)
        switch update {
        case .board(let fit): return layOutFits(overlay.accept(sheet, of: snapshot, fit: fit))
        case .back: return layOutFits(overlay.accept(sheet, of: snapshot, fit: false))
        case .unchanged, .problemChanged, .sheetKept:
            Issue.record("\(update) shows no other sheet")
            return nil
        }
    }
    #expect(try take(try w.read()) == true)
    #expect(settle(&overlay, camera: restingCamera, viewport: smallView).draws.count == 1)

    // The same images and marks under another id, as when a program writes the board again.
    try w.rewrite { [$0[0].merging(["id": "s-00000000-0000-4000-8000-000000000007"]) { $1 }] }
    #expect(try take(try w.read()) == true)
    #expect(overlay.displayed == nil)
    #expect(overlay.plan(camera: restingCamera, viewport: smallView).draws.isEmpty)
    #expect(settle(&overlay, camera: restingCamera, viewport: smallView).draws.count == 1)

    try w.rewrite { sheets in
        sheets + ["Notes", "Plans"].enumerated().map { index, name in
            ["id": "s-00000000-0000-4000-8000-00000000000\(index + 1)", "name": name, "rounds": [], "marks": []]
        }
    }
    _ = try w.read()
    for name in ["Notes", "Plans", "Notes"] {
        #expect(try take(w.status.select(try w.sheet(name), leaving: nil)) == false)
        #expect(overlay.plan(camera: restingCamera, viewport: smallView).draws.isEmpty)
    }
}

@Test("A window that takes a saved temporary board's place shows the sheet that window showed, where it was left, and keeps the dots and the other sheets' views, with a dot for what changed while the board moved")
func savedBoardKeepsItsSheets() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    try w.run("add", "w.tack", "--new-sheet", "Step 3", "a.png=A")
    _ = try w.read()
    let (first, second) = (try w.sheet("Sheet 1"), try w.sheet("Step 2"))
    _ = w.status.select(second, leaving: view(3, 40, 60))
    try w.run("add", "w.tack", "--sheet", "Step 3", "a.png=B")
    _ = try w.read()

    // The board moves, and its sheets change on the way, as an agent has them.
    let saved = w.folder.path("saved.tack")
    try FileManager.default.moveItem(atPath: w.board, toPath: saved)
    try w.run("add", "saved.tack", "--sheet", "Sheet 1", "a.png=B")
    w.status = BoardStatus(replacing: w.status, leaving: view(1, 100, 74))
    #expect(w.tabs == [])
    #expect(w.status.apply(.success(try readSnapshot(saved))) == .back(to: view(1, 100, 74)))
    #expect(w.tabs == ["Sheet 1*", ">Step 2", "Step 3*"])
    #expect(w.status.select(first, leaving: view(1, 100, 74)) == .back(to: view(3, 40, 60)))
}

@Test("A reopened board shows the sheet its window showed last, whichever path leads to the board, or its first sheet when that one is gone")
func reopenedBoardShowsItsLastSheet() throws {
    var w = try SheetWindow()
    let board = w.folder.path("My board.tack"), link = w.folder.path("link.tack")
    try FileManager.default.moveItem(atPath: w.board, toPath: board)
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: board)
    try w.run("add", "My board.tack", "--new-sheet", "Step 2", "a.png=A")
    _ = w.status.apply(.success(try readSnapshot(board)))
    let second = try w.sheet("Step 2")

    // One pair of entries, named by the board's real path, also when another case of a letter or the data volume's own path leads to it.
    for path in [board, board + "/", link, link + "/", w.folder.path("my board.tack"), "/System/Volumes/Data" + board] {
        for url in [URL(filePath: path), URL(filePath: path, directoryHint: .isDirectory)] {
            let entries = SheetDefaults(ofBoardAt: url)
            #expect(entries?.shownKey == "Shown Sheet \(board)" && entries?.askedKey == "Asked Sheet \(board)", "\(url)")
        }
    }
    #expect(SheetDefaults(ofBoardAt: URL(filePath: w.board)) == nil)

    let suite = w.folder.path("defaults")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    /// Has the window of the board at `path`, which shows what `status` says, read `reading`, and gives what it shows then.
    func shown(_ status: BoardStatus, at path: String, reading: String) throws -> BoardStatus {
        var (status, memory) = (status, SheetMemory(ofBoardAt: URL(filePath: path), isTemporary: false, in: defaults))
        _ = memory.apply(.success(try readSnapshot(reading)), to: &status, leaving: { nil })
        return status
    }
    var memory = SheetMemory(ofBoardAt: URL(filePath: board), isTemporary: false, in: defaults)
    #expect(memory.lastShown == nil)
    _ = w.status.select(second, leaving: nil)
    _ = try shown(w.status, at: link, reading: board)
    _ = try shown(w.status, at: w.board, reading: board)
    // A window whose board's path leads to another board now has none of that one's to remember.
    try w.run("new", "other.tack")
    _ = try shown(BoardStatus(), at: link, reading: w.folder.path("other.tack"))
    #expect(defaults.persistentDomain(forName: suite) as? [String: String] == ["Shown Sheet \(board)": second.rawValue])

    memory = SheetMemory(ofBoardAt: URL(filePath: board), isTemporary: false, in: defaults)
    var reopened = BoardStatus(showing: memory.lastShown)
    #expect(memory.apply(.success(try readSnapshot(board)), to: &reopened, leaving: { nil }) == .board(fit: true))
    #expect(reopened.shownSheet?.name.rawValue == "Step 2")
    let gone = try #require(SheetID(rawValue: "s-00000000-0000-4000-8000-000000000009"))
    reopened = BoardStatus(showing: gone)
    _ = reopened.apply(.success(try readSnapshot(board)))
    #expect(reopened.shownSheet?.name.rawValue == "Sheet 1")
}

@Test("A sheet chosen while another board stands at the board's path is remembered once the window's own board is back there, whether or not it changed while it was away, and not before")
func sheetChosenWhileTheBoardIsAwayIsRemembered() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    let suite = w.folder.path("defaults"), aside = w.folder.path("aside.tack")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: URL(filePath: w.board), isTemporary: false, in: defaults)
    var remembered: String? { defaults.string(forKey: "Shown Sheet \(w.board)") }

    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    let (first, second) = (try w.sheet("Sheet 1"), try w.sheet("Step 2"))
    #expect(remembered == first.rawValue)

    for (chosen, before, change, cleared) in [
        (second, first, [], .problemChanged),
        (first, second, ["add", "aside.tack", "--sheet", "Step 2", "a.png=B"], .sheetKept),
    ] as [(SheetID, SheetID, [String], BoardStatus.Update)] {
        try FileManager.default.moveItem(atPath: w.board, toPath: aside)
        try w.run("new", "w.tack")
        _ = memory.apply(.failure(.boardNotFound(path: w.board)), to: &w.status, leaving: { nil })
        _ = memory.choose(chosen, in: &w.status, leaving: { nil })
        #expect(remembered == before.rawValue)

        try FileManager.default.removeItem(atPath: w.board)
        if !change.isEmpty { try #require(try tack(change, in: w.folder).status == 0) }
        try FileManager.default.moveItem(atPath: aside, toPath: w.board)
        #expect(memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil }) == cleared)
        #expect(w.status.shownSheet?.id == chosen && w.status.problem == nil)
        #expect(remembered == chosen.rawValue)
    }

    // The board comes back as a copy, and the sheet remembered before the last click is asked for.
    try FileManager.default.moveItem(atPath: w.board, toPath: aside)
    try FileManager.default.copyItem(atPath: aside, toPath: w.board)
    _ = memory.apply(.failure(.boardNotFound(path: w.board)), to: &w.status, leaving: { nil })
    _ = memory.choose(second, in: &w.status, leaving: { nil })
    try #require(remembered == first.rawValue)
    try #require(SheetDefaults(ofBoardAt: URL(filePath: w.board))).ask(for: first, in: suite)
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.status.shownSheet?.id == first)
    #expect(remembered == first.rawValue)
}

@Test("A sheet another process, or this one, put in the app's defaults for a board, whichever path leads to it, is the one the board's window shows once the board is asked for again, the sheet before left where it was; with none put there since, asking changes nothing")
func boardAskedForShowsTheSheetPutInItsDefaults() async throws {
    var w = try SheetWindow()
    let board = w.folder.path("My board.tack"), link = w.folder.path("link.tack"), suite = w.folder.path("defaults")
    try FileManager.default.moveItem(atPath: w.board, toPath: board)
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: board)
    try w.run("add", "My board.tack", "--new-sheet", "Step 2", "a.png=A")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: URL(filePath: board), isTemporary: false, in: defaults)
    #expect(memory.lastShown == nil)
    _ = memory.apply(.success(try readSnapshot(board)), to: &w.status, leaving: { nil })
    let second = try w.sheet("Step 2")
    /// Has the window, which looks at `view`, answer a request for its board.
    func ask(leaving view: SheetView) throws -> BoardStatus.Update {
        memory.askAgain()
        return memory.apply(.success(try readSnapshot(board)), to: &w.status, leaving: { view })
    }
    #expect(try ask(leaving: view(1, 100, 74)) == .unchanged)

    try #require(SheetDefaults(ofBoardAt: URL(filePath: link, directoryHint: .isDirectory))).ask(for: second, in: suite)
    #expect(try ask(leaving: view(3, 40, 60)) == .board(fit: true))
    #expect(w.tabs == ["Sheet 1", ">Step 2"])
    #expect(try ask(leaving: view(1, 100, 74)) == .unchanged)

    await #expect(processExitsWith: .success) { [board = board as String, suite = suite as String, second = second.rawValue as String] in
        let defaults = try #require(UserDefaults(suiteName: suite))
        let memory = SheetMemory(ofBoardAt: URL(filePath: board), isTemporary: false, in: defaults)
        try #require(memory.lastShown?.rawValue == second)
        try #require(SheetDefaults(ofBoardAt: URL(filePath: board + "/"))).ask(for: .initial, in: suite)
    }
    #expect(try ask(leaving: view(2, 10, 10)) == .back(to: view(3, 40, 60)))
    #expect(w.tabs == [">Sheet 1", "Step 2"])

    // Images added to the sheet shown, in the reading that shows the other one, leave its view where it was.
    try w.run("add", "My board.tack", "--sheet", "Sheet 1", "a.png=B")
    try #require(SheetDefaults(ofBoardAt: URL(filePath: board))).ask(for: second, in: suite)
    #expect(try ask(leaving: view(2, 50, 60)) == .back(to: view(2, 10, 10)))
    try #require(SheetDefaults(ofBoardAt: URL(filePath: board))).ask(for: .initial, in: suite)
    #expect(try ask(leaving: view(2, 10, 10)) == .back(to: view(2, 50, 60)))

    // A click on the tab of the sheet shown ends a request.
    try #require(SheetDefaults(ofBoardAt: URL(filePath: board))).ask(for: second, in: suite)
    #expect(memory.choose(.initial, in: &w.status, leaving: { nil }) == .unchanged)
    #expect(try ask(leaving: view(2, 10, 10)) == .unchanged)

    // The person's own choice since, also since the last request, is the one remembered, and asking for the board keeps it.
    try #require(SheetDefaults(ofBoardAt: URL(filePath: board))).ask(for: .initial, in: suite)
    _ = memory.choose(second, in: &w.status, leaving: { view(1, 1, 1) })
    #expect(try ask(leaving: view(1, 1, 1)) == .unchanged)
    #expect(defaults.persistentDomain(forName: suite) as? [String: String] == ["Shown Sheet \(board)": second.rawValue])
}

@Test("A sheet asked for while the window turns to the one asked for before is shown once the board is asked for again")
func requestMadeWhileAnotherIsAnsweredIsShown() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    let suite = w.folder.path("defaults"), url = URL(filePath: w.board)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    let entries = try #require(SheetDefaults(ofBoardAt: url))
    try entries.ask(for: try w.sheet("Step 2"), in: suite)
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: {
        #expect(throws: Never.self) { try entries.ask(for: .initial, in: suite) }
        return nil
    })
    #expect(w.tabs == ["Sheet 1", ">Step 2"])
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.tabs == [">Sheet 1", "Step 2"])
}

@Test("A picture asked for shows the sheet it is on, and the window gets it once, also when that sheet shows already. While something is typed or the window is busy it waits, as a sheet does only for what is typed, and a tab chosen takes its place. One the board does not have changes nothing and waits for a reading that has it")
func pictureAskedForIsGivenOnce() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=B", "a.png=C")
    let suite = w.folder.path("defaults"), url = URL(filePath: w.board)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    let entries = try #require(SheetDefaults(ofBoardAt: url)), panels = try readSnapshot(w.board).board.panels
    func ask(for picture: PanelID, staying: Bool = false, busy: Bool = false) throws -> PanelID? {
        try entries.ask(for: picture, in: suite)
        memory.askAgain()
        _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, staying: staying, busy: busy, leaving: { nil })
        return memory.takePicture()
    }
    let (a, b, c) = (panels[0].id, panels[1].id, panels[2].id)

    #expect(try ask(for: c) == c)
    #expect(w.tabs == ["Sheet 1", ">Step 2"] && memory.answered == 1 && entries.request(in: defaults) == nil)
    let again = memory.takePicture()
    #expect(again == nil)

    #expect(try ask(for: b, staying: true) == nil)
    #expect(memory.waitingRequest(in: w.status) != nil && memory.answered == 1)
    let update = memory.answer(in: &w.status, leaving: { nil }), late = memory.takePicture()
    #expect(update == .unchanged && late == b && memory.answered == 2)

    #expect(try ask(for: a, busy: true) == nil)
    #expect(w.tabs == ["Sheet 1", ">Step 2"] && memory.waitsForPicture(in: w.status))
    _ = memory.answer(in: &w.status, busy: true, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", ">Step 2"] && memory.answered == 2)
    _ = memory.answer(in: &w.status, leaving: { nil })
    #expect(memory.takePicture() == a && w.tabs == [">Sheet 1", "Step 2"] && !memory.waitsForPicture(in: w.status))
    try entries.ask(for: try w.sheet("Step 2"), in: suite)
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, busy: true, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", ">Step 2"] && memory.answered == 4)

    #expect(try ask(for: a, staying: true) == nil)
    _ = memory.choose(try w.sheet("Step 2"), in: &w.status, leaving: { nil })
    #expect(memory.waitingRequest(in: w.status) == nil && entries.request(in: defaults) == nil)

    #expect(try ask(for: .generate()) == nil)
    #expect(w.tabs == ["Sheet 1", ">Step 2"] && memory.answered == 4 && entries.request(in: defaults) != nil)
}

@Test("A sheet asked for while numbers are typed does not show between them and the sheet chosen by hand, which takes its place; once the numbers are refused it waits on")
func sheetChosenAfterNumbers() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    try w.run("add", "w.tack", "--new-sheet", "Step 3", "a.png=A")
    let suite = w.folder.path("defaults"), url = URL(filePath: w.board)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    var editing = BoardEditing()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    let entries = try #require(SheetDefaults(ofBoardAt: url)), third = try w.sheet("Step 3")
    try entries.ask(for: try w.sheet("Step 2"), in: suite)
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, staying: true, leaving: { nil })
    #expect(w.tabs == [">Sheet 1", "Step 2", "Step 3"] && editing.answersRequests)

    editing.leave()
    #expect(!editing.answersRequests && memory.waitingRequest(in: w.status) != nil)
    editing.dropDestination()
    #expect(editing.answersRequests)

    editing.leave()
    let commit = editing.go(to: .sheet(third))
    guard case .nothing = commit else { Issue.record("Nothing else was typed"); return }
    let destination = editing.takeDestination()
    #expect(destination == .sheet(third) && editing.answersRequests)
    _ = memory.choose(third, in: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", "Step 2", ">Step 3"] && memory.answered == 0 && memory.waitingRequest(in: w.status) == nil)
    #expect(entries.request(in: defaults) == nil)
}

@Test("A sheet asked for while the plus makes one is shown once the board is asked for again: that the window goes to the one made is nobody's choice against it")
func sheetMadeLeavesTheRequest() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    let suite = w.folder.path("defaults"), url = URL(filePath: w.board)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    var editing = SheetEditing()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    let asked = editing.makeSheet(in: w.status, answered: memory.answered)
    let change = try #require(asked), outcome = change.perform(on: url)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    let entries = try #require(SheetDefaults(ofBoardAt: url)), second = try w.sheet("Step 2")
    try entries.ask(for: second, in: suite)

    editing.ended(change, outcome, in: w.status)
    let made = editing.takeNewSheet(in: w.status, answered: memory.answered)
    _ = memory.show(try #require(made), in: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", "Step 2", ">Sheet 2"])
    #expect(entries.request(in: defaults)?.wanted == .sheet(second))
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", ">Step 2", "Sheet 2"])
}

@Test("A request is for the board it was made for: a tab clicked in the window of a board that is no longer at its path leaves the request for the one there now")
func clickLeavesTheRequestOfAnotherBoard() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    let suite = w.folder.path("defaults"), url = URL(filePath: w.board)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })

    try FileManager.default.moveItem(atPath: w.board, toPath: w.folder.path("aside.tack"))
    try w.run("new", "w.tack")
    try w.run("add", "w.tack", "--new-sheet", "Blue", "a.png=A")
    _ = memory.apply(.failure(.boardNotFound(path: w.board)), to: &w.status, leaving: { nil })
    let blue = try #require(try readSnapshot(w.board).board.sheets.last).id
    try #require(SheetDefaults(ofBoardAt: url)).ask(for: blue, in: suite)
    _ = memory.choose(try w.sheet("Step 2"), in: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", ">Step 2"])

    var opened = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    w.status = BoardStatus(showing: opened.lastShown)
    _ = opened.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", ">Blue"])
}

@Test("A sheet asked for on a board that is no longer at its path is not shown by the board there now, though that one has a sheet of the same id: neither where it is opened nor where a temporary board is saved there", arguments: [true, false])
func requestForAnotherBoardIsNotAnswered(isSavedThere: Bool) throws {
    var w = try SheetWindow()
    try w.run("new", "saved.tack")
    try w.run("add", "saved.tack", "--sheet", "Sheet 1", "a.png=A")
    try w.run("add", "saved.tack", "--new-sheet", "Work", "a.png=A")
    let suite = w.folder.path("defaults"), url = URL(filePath: w.board), saved = w.folder.path("saved.tack")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    _ = w.status.apply(.success(try readSnapshot(saved)))
    let work = try w.sheet("Work")
    _ = w.status.select(work, leaving: nil)
    let left = BoardStatus(replacing: w.status, leaving: view(3, 40, 60))

    // The board there first was open before. (Defaults at a path with no file yet go on giving a value taken out of them.)
    var (first, memory) = (BoardStatus(), SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults))
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &first, leaving: { nil })
    try #require(SheetDefaults(ofBoardAt: url)).ask(for: .initial, in: suite)
    try FileManager.default.moveItem(atPath: w.board, toPath: w.folder.path("aside.tack"))
    try FileManager.default.moveItem(atPath: saved, toPath: w.board)
    let request = try #require(SheetDefaults(ofBoardAt: url)?.request(in: defaults))
    memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    w.status = isSavedThere ? left : BoardStatus(showing: work)
    #expect(memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { view(3, 40, 60) })
        == (isSavedThere ? .back(to: view(3, 40, 60)) : .board(fit: true)))
    #expect(w.tabs == ["Sheet 1", ">Work"])
    #expect(request.wanted == .sheet(.initial) && request.folder != w.status.shown?.folderID)
}

@Test("A sheet made and asked for while an older reading was on its way is shown by the reading its own request brings; one asked for that the board no longer has changes nothing, and the board reopens on the sheet its window showed last")
func requestOutlivesAReadingWithoutItsSheet() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    let suite = w.folder.path("defaults"), url = URL(filePath: w.board)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    _ = memory.choose(try w.sheet("Step 2"), in: &w.status, leaving: { nil })

    memory.askAgain()
    let older = try readSnapshot(w.board)
    try w.run("add", "w.tack", "--new-sheet", "Step 3", "a.png=A")
    let third = try #require(try readSnapshot(w.board).board.sheets.last).id
    try #require(SheetDefaults(ofBoardAt: url)).ask(for: third, in: suite)
    _ = memory.apply(.success(older), to: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", ">Step 2"])
    memory.askAgain()
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", "Step 2", ">Step 3"])

    let gone = try #require(SheetID(rawValue: "s-00000000-0000-4000-8000-000000000009"))
    try #require(SheetDefaults(ofBoardAt: url)).ask(for: gone, in: suite)
    memory = SheetMemory(ofBoardAt: url, isTemporary: false, in: defaults)
    w.status = BoardStatus(showing: memory.lastShown)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.tabs == ["Sheet 1", "Step 2", ">Step 3"])
}

@Test("A temporary board's window shows the sheet asked for, each time it is, and leaves none in the app's defaults")
func temporaryBoardShowsTheSheetAskedFor() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    let suite = w.folder.path("defaults")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var memory = SheetMemory(ofBoardAt: URL(filePath: w.board), isTemporary: true, in: defaults)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    let (first, second) = (try w.sheet("Sheet 1"), try w.sheet("Step 2"))
    for _ in 0..<2 {
        try #require(SheetDefaults(ofBoardAt: URL(filePath: w.board))).ask(for: second, in: suite)
        memory.askAgain()
        _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
        #expect(w.status.shownSheet?.id == second)
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty != false)
        _ = memory.choose(first, in: &w.status, leaving: { nil })
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty != false)
    }

    // Reopened after a crash that came before the window showed the sheet.
    try #require(SheetDefaults(ofBoardAt: URL(filePath: w.board))).ask(for: second, in: suite)
    memory = SheetMemory(ofBoardAt: URL(filePath: w.board), isTemporary: true, in: defaults)
    w.status = BoardStatus(showing: memory.lastShown)
    _ = memory.apply(.success(try readSnapshot(w.board)), to: &w.status, leaving: { nil })
    #expect(w.status.shownSheet?.id == second)
}

@Test("The command an empty sheet shows adds to that sheet when a shell runs it, whatever the sheet is called, and says that the sheet, not the board, has no images; on a board with one sheet it names the board alone", arguments: [
    "Step 2", "Before 'after' $HOME", "--help", "--new-sheet", "'\u{301}; touch made-by-the-name; echo '", "A\\\\B\\",
])
func emptySheetCommandReachesItsSheet(name: String) throws {
    var w = try SheetWindow()
    try writeImage(w.folder.path("b.png"), width: 50, height: 50)
    /// What a shell with `tack` on its path makes of `command`, typed in the folder.
    func shell(_ command: String) throws -> CommandResult {
        let products = URL(filePath: productPath("tack")).deletingLastPathComponent().filePath
        return try RunningCommand("/bin/sh", ["-c", "PATH='\(products)':/usr/bin:/bin\n\(command)"], in: w.folder).finish()
    }

    let id = "s-00000000-0000-4000-8000-000000000002"
    try w.rewrite { $0 + [["id": id, "name": name, "rounds": [], "marks": []]] }
    _ = try w.read()
    #expect(w.status.emptySheet(ofBoardAt: w.board) == nil)
    _ = w.status.select(try w.sheet(name), leaving: nil)
    let empty = try #require(w.status.emptySheet(ofBoardAt: w.board))
    #expect(empty.headline == "This sheet has no images yet")
    let added = try shell(empty.command)
    #expect(added.status == 0, "\(empty.command): \(added.stderr)")
    _ = try w.read()
    #expect(w.status.board?.sheets.map(\.rounds.count) == [1, 1])
    #expect(w.status.shownSheet?.rounds.first?.panels.count == 2)

    // The command an error gives to list the sheet follows the same rule.
    let sheet = try #require(w.status.shownSheet)
    let listed = try shell(SheetPlace(board: w.board, sheet: sheet).listCommand)
    #expect(listed.status == 0, "\(listed.stderr)")
    let output = try JSONSerialization.jsonObject(with: Data(listed.stdout.utf8)) as? [String: Any]
    #expect(output?["sheet"] as? [String: String] == ["id": id, "name": name])
    #expect(!FileManager.default.fileExists(atPath: w.folder.path("made-by-the-name")))

    // A backslash stands outside the quotes, where every shell reads two as one: fish does so inside them too.
    #expect(shellQuoted("A\\B") == "'A'\\\\'B'")

    let one = w.folder.path("It's one.tack")
    try w.run("new", "It's one.tack")
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(one)))
    #expect(status.emptySheet(ofBoardAt: one)
        == EmptySheet(headline: "This board has no images yet", command: "tack add '\(w.folder.path("It'\\''s one.tack"))' a.png b.png"))
}

// MARK: - The small pictures in the tabs

@Test("A sheet's small picture has the whole of it in 46 x 28 points, the room of the labels included, and reads each image once, the largest first and at most 32")
func previewsHoldTheWholeSheet() {
    func panel(_ image: Int, _ width: Int, _ height: Int) -> Panel {
        let digest = String(repeating: "0", count: 60) + String(format: "%04d", image)
        return Panel(
            id: PanelID.generate(), label: nil, image: ImageRef(digest: ImageDigest(rawValue: digest)!, fileExtension: "png")!,
            size: PixelSize(width: width, height: height)!)
    }
    func preview(_ rounds: (columns: Int, panels: [Panel])...) -> SheetPreview {
        SheetPreview(of: rounds.map { Round(id: RoundID.generate(), columns: ColumnCount($0.columns)!, panels: $0.panels)! })
    }
    func expect(_ preview: SheetPreview, _ frames: [CGRect], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(preview.places.count == frames.count, sourceLocation: sourceLocation)
        for (place, frame) in zip(preview.places, frames) {
            for side in [\CGRect.minX, \.minY, \.width, \.height] {
                #expect(abs(place.frame[keyPath: side] - frame[keyPath: side]) < 1e-9, "\(place.frame)", sourceLocation: sourceLocation)
            }
        }
    }

    // The sheet is 840 x 480: a first round of 48 + 200 with cells 240 apart, 80 below it, and a second one of 70 + 82.
    // 42 x 24 points, what the margin of 2 leaves, are 1/20 of it.
    let two = preview((3, [panel(1, 160, 200), panel(2, 160, 100), panel(1, 160, 200)]), (1, [panel(3, 840, 82)]))
    expect(two, [
        CGRect(x: 2, y: 4.4, width: 8, height: 10), CGRect(x: 14, y: 4.4, width: 8, height: 5),
        CGRect(x: 26, y: 4.4, width: 8, height: 10), CGRect(x: 2, y: 21.9, width: 42, height: 4.1),
    ])
    #expect(two.places.map(\.image) == [1, 2, 1, 3].map { panel($0, 1, 1).image })
    #expect(two.toRead.map(\.image) == [3, 1, 2].map { panel($0, 1, 1).image })

    // 300 x 348: 24 points high, 24 / 348 of it, and in the middle of the width.
    expect(preview((1, [panel(1, 300, 300)])), [CGRect(x: 12.655172413793103, y: 5.310344827586207, width: 20.689655172413794, height: 20.689655172413794)])

    let many = preview((8, (1...40).map { panel($0, $0 == 40 ? 200 : 100, 100) }))
    #expect(many.places.count == 40)
    #expect(many.toRead.map(\.image) == ([40] + Array(1...31)).map { panel($0, 1, 1).image })

    let empty = SheetPreview(of: [])
    #expect(empty.places == [] && empty.toRead == [])
}

@Test("An image is read from its thumbnail while that has the pixels of its largest place in the picture, two to a point, and else from the stored image with as many as that place, never more than it has itself")
func picturesReadTheStoredImageWhereTheThumbnailIsTooSmall() {
    func panel(_ image: Int, _ width: Int, _ height: Int) -> Panel {
        let digest = String(repeating: "0", count: 60) + String(format: "%04d", image)
        return Panel(
            id: PanelID.generate(), label: nil, image: ImageRef(digest: ImageDigest(rawValue: digest)!, fileExtension: "png")!,
            size: PixelSize(width: width, height: height)!)
    }
    /// What each image is read from for a picture of one row of `panels`, the largest image first.
    func sources(_ panels: [Panel], size: CGSize) -> [SheetPreview.Source] {
        let preview = SheetPreview(of: [Round(id: RoundID.generate(), columns: ColumnCount(panels.count)!, panels: panels)!], size: size)
        return preview.toRead.map(preview.source(of:))
    }
    // The margin of 8 leaves 320 x 200 points.
    let large = CGSize(width: 336, height: 216)

    // With its label the sheet is 1600 x 1000, and 320 points wide in the picture.
    let one = panel(1, 1600, 867)
    #expect(sources([one], size: large) == [.stored(longestSide: 640)])
    // Eight are 13360 wide, 80 apart: each has 38 points.
    let eight = [one] + (2...8).map { panel($0, 1600, 867) }
    #expect(sources(eight, size: large) == Array(repeating: .thumbnail, count: 8))
    // 200 points wide, but the thumbnail has all of its 200 pixels. One of 300 is asked for no more than those.
    #expect(sources([panel(1, 200, 152)], size: large) == [.thumbnail])
    #expect(sources([panel(1, 300, 152)], size: large) == [.stored(longestSide: 300)])
    // 3120 x 1000: the first place is 41 points wide and the second 155.9.
    #expect(sources([panel(1, 400, 217), panel(1, 1520, 873)], size: large) == [.stored(longestSide: 312)])

    // A tab's picture has 92 pixels at the most.
    #expect(sources([one], size: SheetPreview.size) == [.thumbnail])
}

@Test("A sheet's small picture is drawn once, and again when images are added to the sheet, on screen or not, or another board takes the path, though it is a copy; not for a mark, a name or another sheet shown. One that comes after the images changed is not shown")
func previewsFollowTheImages() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    _ = try w.read()
    let first = SheetID.initial, second = try w.sheet("Step 2")
    var previews = SheetPreviews<String>()
    /// Has the tabs hear of the reading on screen and draws every picture asked for: gives their sheets.
    func drawn(_ picture: String, among sheets: [SheetID]? = nil, size: CGSize = SheetPreview.size) throws -> [SheetID] {
        previews.read(try #require(w.status.shown))
        var drawn: [SheetID] = []
        while drawn.count < 9, let request = previews.next(among: sheets ?? [second, first], size: size) {
            previews.take(picture, for: request)
            drawn.append(request.sheet)
        }
        return drawn
    }
    func pictures() -> [String?] { [first, second].map { previews.picture(of: $0) } }

    #expect(try drawn("a", among: [second]) == [second])
    #expect(try drawn("b") == [first])
    #expect(pictures() == ["b", "a"])

    try w.mark("Step 2")
    _ = try w.read()
    #expect(try drawn("c") == [])
    try w.rewrite { sheets in sheets.map { $0.merging(["name": "\($0["name"]!)!"]) { $1 } } }
    _ = try w.read()
    #expect(try drawn("c") == [])
    _ = w.status.select(second, leaving: nil)
    #expect(try drawn("c") == [])

    // Sheet 1 is not on screen. The picture it has stays until the next one is drawn.
    try w.run("add", "w.tack", "--sheet", "Sheet 1!", "a.png=B")
    _ = try w.read()
    previews.read(try #require(w.status.shown))
    #expect(pictures() == ["b", "a"])
    let late = try #require(previews.next(among: [first]))
    #expect(late.rounds.count == 2)
    try w.run("add", "w.tack", "--sheet", "Sheet 1!", "a.png=C")
    _ = try w.read()
    previews.read(try #require(w.status.shown))
    previews.take("late", for: late)
    #expect(pictures() == ["b", "a"])
    #expect(try drawn("c") == [first])
    #expect(pictures() == ["c", "a"])

    // A copy has the same sheets, images and revision.
    try w.run("add", "w.tack", "--sheet", "Sheet 1!", "a.png=D")
    _ = try w.read()
    previews.read(try #require(w.status.shown))
    let left = try #require(previews.next(among: [first]))
    let aside = w.folder.path("aside.tack")
    try FileManager.default.moveItem(atPath: w.board, toPath: aside)
    try FileManager.default.copyItem(atPath: aside, toPath: w.board)
    _ = try w.read()
    previews.read(try #require(w.status.shown))
    #expect(pictures() == [nil, nil])
    previews.take("late", for: left)
    #expect(pictures() == [nil, nil])
    #expect(try drawn("d") == [second, first])

    // One of another size is drawn anew, and the one there is stays until then. One that comes after the size changed
    // again is shown, and does not count as done.
    let (small, large) = (CGSize(width: 212, height: 132), CGSize(width: 336, height: 210))
    let outgrown = try #require(previews.next(among: [first], size: small))
    #expect(outgrown.size == small)
    #expect(pictures() == ["d", "d"])
    previews.take("small", for: outgrown)
    #expect(pictures() == ["small", "d"])
    #expect(try drawn("large", size: large) == [second, first])
    #expect(pictures() == ["large", "large"])
    try w.mark("Step 2!")
    try w.rewrite { sheets in sheets.map { $0.merging(["name": "\($0["name"]!)!"]) { $1 } } }
    #expect(try w.read() == .board(fit: false))
    _ = w.status.select(first, leaving: nil)
    #expect(try drawn("e", size: large) == [])
}

@Test("The small picture of a sheet goes as soon as one of the images on it does, on screen or not, and one that was being drawn before is not shown once they are back: it is drawn again. The sheet has a dot until it is shown, and says how many images it has, or that it is empty only with no mark on it")
func previewsForgetPicturesTakenAway() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "X", "a.png=A", "a.png=B")
    try w.ink("X", from: [1, 1], to: [190, 140])
    _ = try w.read()
    let x = try w.sheet("X")
    func contents() -> String? { w.status.board?.sheets.first { $0.id == x }?.contents }
    var previews = SheetPreviews<String>()
    previews.read(try #require(w.status.shown))
    previews.take("before", for: try #require(previews.next(among: [x])))
    let large = CGSize(width: 336, height: 210)
    let underWay = try #require(previews.next(among: [x], size: large))
    #expect(previews.picture(of: x) == "before" && contents() == "2 images")

    let pieces = try w.take(from: x)
    #expect(try w.read() == .sheetKept)
    previews.read(try #require(w.status.shown))
    #expect(previews.picture(of: x) == nil && contents() == "0 images")
    #expect(w.tabs == [">Sheet 1", "X*"])

    _ = try BoardFolder.open(at: URL(filePath: w.board)).make(.putting(pieces))
    #expect(try w.read() == .sheetKept)
    previews.read(try #require(w.status.shown))
    previews.take("late", for: underWay)
    #expect(previews.picture(of: x) == nil && contents() == "2 images")
    #expect(w.tabs == [">Sheet 1", "X*"])
    let fresh = try #require(previews.next(among: [x], size: large))
    #expect(fresh.rounds == underWay.rounds)
    previews.take("fresh", for: fresh)
    #expect(previews.picture(of: x) == "fresh")
    _ = w.status.select(x, leaving: view(1, 100, 74))
    #expect(w.tabs == ["Sheet 1", ">X"])

    try w.rewrite { sheets in [sheets[0], sheets[1].merging(["rounds": [Any](), "marks": [Any]()]) { $1 }] }
    _ = try w.read()
    #expect(contents() == "Empty")
}

@Test("Another label for a round puts a dot on its sheet while a different one shows, and has no picture of the sheet drawn again at the size it has; one being drawn meanwhile is taken")
func roundLabelsChangeNoPicture() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    _ = try w.read()
    let first = SheetID.initial, second = try w.sheet("Step 2")
    let round = BoardObject.round(try #require(w.status.shownSheet?.rounds.first).id)
    let folder = try BoardFolder.open(at: URL(filePath: w.board))
    let (red, blue) = (BoardLabel("Red"), BoardLabel("Blue"))
    _ = try folder.relabel(LabelChange(round, on: first, from: nil, to: red))
    _ = try w.read()
    var previews = SheetPreviews<String>()
    previews.read(try #require(w.status.shown))
    for _ in 1...2 { previews.take("drawn", for: try #require(previews.next(among: [first, second]))) }
    #expect(previews.next(among: [first, second])?.sheet == nil)
    let large = CGSize(width: 336, height: 210)
    let underWay = try #require(previews.next(among: [first], size: large))

    _ = w.status.select(second, leaving: nil)
    _ = try folder.relabel(LabelChange(round, on: first, from: red, to: blue))
    #expect(try w.read() == .sheetKept)
    #expect(w.tabs == ["Sheet 1*", ">Step 2"])
    previews.read(try #require(w.status.shown))
    #expect(previews.next(among: [first, second])?.sheet == nil)
    previews.take("large", for: underWay)
    #expect(previews.picture(of: first) == "large")
}

@MainActor
@Test("A window has its sheets in the title row with small pictures unless the app's defaults say otherwise; a value there that says nothing stays; what is chosen of the ways to show them is written, on the left and in the bottom bar without a word on the pictures, and heard once by each window")
func sheetsAreShownAsTheDefaultsSay() throws {
    let folder = try TemporaryFolder()
    let suite = folder.path("defaults")
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var heard: [String] = []
    let window = SheetSettings(in: defaults) { heard.append("window") }
    let other = SheetSettings(in: defaults) { heard.append("other") }
    var stored: NSDictionary? { defaults.persistentDomain(forName: suite) as NSDictionary? }
    #expect(window.showsThumbnails && other.showsThumbnails)
    #expect(window.placement == .titleRow && other.placement == .titleRow)
    #expect(window.style == .titleRowPictures && other.style == .titleRowPictures)
    #expect(stored == nil)
    for value in [7, "future"] as [Any] {
        defaults.set(value, forKey: "Sheet Placement")
        #expect(window.style == .titleRowPictures && other.style == .titleRowPictures, "\(value)")
        #expect(stored == ["Sheet Placement": value])
    }

    window.style = .titleRowNames
    #expect(!window.showsThumbnails && !other.showsThumbnails)
    #expect(window.style == .titleRowNames && other.style == .titleRowNames)
    #expect(heard.sorted() == ["other", "window"])
    #expect(stored == ["Sheet Placement": "title", "Sheet Thumbnails": false])
    other.style = .titleRowPictures
    #expect(window.showsThumbnails && other.showsThumbnails)
    #expect(window.style == .titleRowPictures && other.style == .titleRowPictures)
    #expect(heard.sorted() == ["other", "other", "window", "window"])
    #expect(stored == ["Sheet Placement": "title", "Sheet Thumbnails": true])
    window.style = .leftSide
    #expect(stored == ["Sheet Placement": "left", "Sheet Thumbnails": true])

    for value in ["NO", 7, [false]] as [Any] {
        defaults.set(value, forKey: "Sheet Thumbnails")
        #expect(window.showsThumbnails, "\(value)")
        #expect(defaults.object(forKey: "Sheet Thumbnails") as? NSObject == value as? NSObject)
    }

    window.style = .titleRowNames
    heard = []
    for value in [7, "future"] as [Any] {
        defaults.set(value, forKey: "Sheet Placement")
        #expect(window.placement == .titleRow && other.placement == .titleRow, "\(value)")
        #expect(defaults.object(forKey: "Sheet Placement") as? NSObject == value as? NSObject)
    }
    window.style = .leftSide
    #expect(window.placement == .left && other.placement == .left)
    #expect(window.style == .leftSide && other.style == .leftSide)
    #expect(stored == ["Sheet Placement": "left", "Sheet Thumbnails": false])
    other.style = .titleRowNames
    #expect(window.placement == .titleRow && other.placement == .titleRow)
    #expect(stored == ["Sheet Placement": "title", "Sheet Thumbnails": false])
    #expect(heard.sorted() == ["other", "other", "window", "window"])
    #expect(!window.showsThumbnails && !other.showsThumbnails)

    heard = []
    window.style = .bottomBar
    #expect(window.placement == .bottom && other.placement == .bottom)
    #expect(window.style == .bottomBar && other.style == .bottomBar)
    #expect(heard.sorted() == ["other", "window"])
    #expect(stored == ["Sheet Placement": "bottom", "Sheet Thumbnails": false])
    other.style = .titleRowNames
    #expect(window.style == .titleRowNames && other.style == .titleRowNames)
    #expect(heard.sorted() == ["other", "other", "window", "window"])
    #expect(stored == ["Sheet Placement": "title", "Sheet Thumbnails": false])
    window.style = .titleRowPictures
    other.style = .bottomBar
    #expect(stored == ["Sheet Placement": "bottom", "Sheet Thumbnails": true])
}

@Test("Pictures that go to another sheet are one round there, side by side in reading order, below what it has, whichever was clicked first, and their marks lie over its own in the order they had. What stays keeps its mark, and the sheet they left its view. The other sheet gets a dot, and undone all is as it was on both, at one revision more each time")
func picturesGoToAnotherSheet() throws {
    var w = try SheetWindow()
    for (name, shade) in [("b.png", 1), ("c.png", 2), ("d.png", 3)] { try writeImage(w.folder.path(name), width: 200, height: 100, shade: shade) }
    try w.run("new", "m.tack", "--sheet", "X")
    try w.run("add", "m.tack", "-c", "3", "a.png=A", "b.png=B", "c.png=C")
    try w.run("add", "m.tack", "--new-sheet", "Y", "d.png=D")
    /// Puts a line on the picture labelled `label` of the sheet named `sheet`, above the marks there are.
    func ink(_ label: String, on sheet: String) throws {
        let line: [String: Any] = ["op": "create", "type": "line", "on": ["label": label], "from": [1, 1], "to": [20, 20]]
        let revision = try BoardFolder.open(at: URL(filePath: w.folder.path("m.tack"))).read().revision.value
        try JSONSerialization.data(withJSONObject: ["revision": revision, "ops": [line]] as [String: Any])
            .write(to: w.folder.url.appending(path: "ink.json"))
        try w.run("mark", "m.tack", "--sheet", sheet, "ink.json")
    }
    for label in ["C", "B", "A"] { try ink(label, on: "X") }
    try ink("D", on: "Y")
    let url = URL(filePath: w.folder.path("m.tack"))
    func onDisk() throws -> Board { try BoardFolder.open(at: url).read() }
    /// The labels of what the marks of a sheet are on, in layer order.
    func layers(_ sheet: BoardSheet) -> String {
        sheet.marks.map { mark in sheet.rounds.flatMap(\.panels).first { $0.id == mark.panel }?.label ?? "-" }.joined()
    }
    let before = try onDisk()
    #expect(before.sheets.map(layers) == ["CBA", "D"] && before.revision == Revision(6))

    var selection = BoardSelection()
    var editing = BoardEditing()
    _ = w.status.apply(.success(try readSnapshot(url.filePath)))
    selection.read(w.status.shownSheet, in: w.status.shown?.folderID)
    let drawn = DrawnBoard(
        layout: BoardLayout(rounds: before.sheets[0].rounds), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
        viewport: Viewport(size: ViewSize(width: 1000, height: 700), backingScale: 1))
    /// Makes `commit` as the window does, and has it show the board then.
    func make(_ commit: BoardEditing.Commit) throws -> BoardEdit {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "nothing to write: \(commit)") }
        let completed = EditWrite(edit, on: url, in: WindowID()).perform()
        editing.ended(completed.edit, completed.outcome, in: w.status)
        _ = w.status.take(try completed.outcome.get())
        selection.read(w.status.shownSheet, in: w.status.shown?.folderID)
        return completed.edit
    }
    // The middle of C is at (660, 98), and A's at (100, 98).
    selection.press(at: ViewPoint(x: 660, y: 98), in: drawn, holding: .none, clicks: 1)
    selection.release(at: ViewPoint(x: 660, y: 98), in: drawn)
    selection.press(at: ViewPoint(x: 100, y: 98), in: drawn, holding: .command, clicks: 1)
    let y = before.sheets[1], chosen = selection.kept
    let dropped = selection.drop(at: ViewPoint(x: 100, y: 690), in: drawn, over: .sheet(y, name: y.name))
    _ = try make(editing.make(try #require(dropped)))

    let after = try onDisk()
    #expect(after.revision == Revision(7))
    #expect(after.sheets.map(layers) == ["B", "DCA"])
    let panels = before.sheets[0].rounds[0].panels
    #expect(after.sheets[0].rounds.map(\.panels) == [[panels[1]]] && after.sheets[0].rounds[0].id == before.sheets[0].rounds[0].id)
    #expect(after.sheets[1].rounds.count == 2 && after.sheets[1].rounds[0] == y.rounds[0])
    let round = try #require(after.sheets[1].rounds.last)
    #expect(round.panels == [panels[0], panels[2]] && round.columns.value == 2 && round.label == nil)
    #expect(w.tabs == [">X", "Y*"])
    #expect(selection.isEmpty)

    _ = w.status.select(y.id, leaving: view(1, 100, 75))
    let undone = try make(editing.step(.undo, in: w.status))
    #expect(try onDisk().sheets == before.sheets && onDisk().revision == Revision(8))
    #expect(undone.change.sheet == before.sheets[0].id && undone.selects == chosen)
    let back = w.status.select(undone.change.sheet, leaving: view(1, 0, 0))
    #expect(back == .back(to: view(1, 100, 75)))
}

@Test("Pictures held near the end of what shows of the cells on the left scroll them, 120 points a second and no further than the last one, and the cell that comes under the pointer is where they go. Renamed by then, it takes none, and the window stays where it is: what the person let them go on had another name. The sheet they are on is no place to go")
func cellsScrollUnderWhatIsMoved() throws {
    var w = try SheetWindow()
    for name in ["Step 2", "Step 3", "Step 4", "Y"] { try w.run("add", "w.tack", "--new-sheet", name, "a.png=A") }
    _ = try w.read()
    let source = try w.sheet("Sheet 1"), url = URL(filePath: w.board)
    /// Five cells, 88 high and 90 apart, from 5 on, with 360 of their 460 points in view from `offset` on.
    func row(at offset: Double) -> SheetAim.Row {
        SheetAim.Row(
            axis: .down, cells: w.status.tabs.enumerated().map { index, tab in
                .init(sheet: tab.id, name: tab.name, frame: ViewRect(x: 5, y: 5 + 90 * Double(index), width: 110, height: 88))
            }, visible: ViewRect(x: 0, y: offset, width: 120, height: 360), length: 460)
    }
    /// The point of the row that is 352 down in what shows of it, 8 above its end.
    func point(at offset: Double) -> ViewPoint { ViewPoint(x: 60, y: offset + 352) }

    var aim = SheetAim(from: source)
    var offset = 0.0
    aim.aim(at: point(at: offset), in: row(at: offset))
    #expect(aim.offer?.name.rawValue == "Step 4")
    for _ in 0..<30 {
        offset += aim.distance(over: 1 / 60, at: point(at: offset), in: row(at: offset))
        aim.aim(at: point(at: offset), in: row(at: offset))
    }
    expectNear(offset, 60, "half a second of scrolling")
    #expect(try aim.offer?.name.rawValue == "Y" && aim.offer?.sheet == w.sheet("Y"))
    #expect(aim.distance(over: 1, at: point(at: offset), in: row(at: offset)) == 100 - offset)

    var selection = BoardSelection()
    selection.read(w.status.shownSheet, in: w.status.shown?.folderID)
    let drawn = DrawnBoard(
        layout: BoardLayout(rounds: try #require(w.status.shownSheet).rounds),
        projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 200, y: 100))),
        viewport: Viewport(size: ViewSize(width: 1000, height: 700), backingScale: 1))
    selection.press(at: ViewPoint(x: 300, y: 200), in: drawn, holding: .none, clicks: 1)
    try w.rewrite { sheets in sheets.map { $0["name"] as? String == "Y" ? $0.merging(["name": "Z"]) { $1 } : $0 } }
    _ = try w.read()
    aim.aim(at: point(at: offset), in: row(at: offset))
    let offer = try #require(aim.offer), before = try w.onDisk()
    #expect(offer.name.rawValue == "Y")
    let target = try #require(w.status.board?.sheets.first { $0.id == offer.sheet })
    let dropped = selection.drop(at: ViewPoint(x: 60, y: 452), in: drawn, over: .sheet(target, name: offer.name))
    var editing = BoardEditing()
    guard case .write(let edit) = editing.make(try #require(dropped)) else { throw TackError.boardNotFound(path: "nothing to write") }
    let completed = EditWrite(edit, on: url, in: WindowID()).perform()
    editing.ended(completed.edit, completed.outcome, in: w.status)
    guard case .failure(let refusal) = completed.outcome else { throw TackError.boardNotFound(path: "it was made") }
    #expect(completed.edit.news(of: refusal).message == "That sheet changed. Choose it again.")
    #expect(try w.onDisk() == before && w.tabs == [">Sheet 1", "Step 2", "Step 3", "Step 4", "Z"])

    // Away from it and back, it is offered by the name it has now.
    aim.aim(at: nil, in: row(at: offset))
    #expect(aim.offer == nil)
    aim.aim(at: point(at: offset), in: row(at: offset))
    #expect(aim.offer?.name.rawValue == "Z")
    aim.aim(at: ViewPoint(x: 60, y: 40), in: row(at: 0))
    #expect(aim.offer == nil)
}

/// The tabs of sheets with these names, each of which stands for one sheet, with `shown` on screen.
private func rowTabs(_ names: String..., shown: String) throws -> [SheetTab] {
    try names.map { name in
        SheetTab(id: try rowSheet(name), name: try #require(SheetName(name)), isShown: name == shown, hasChanges: false)
    }
}

/// The sheet `name`, two characters long, stands for.
private func rowSheet(_ name: String) throws -> SheetID {
    let code = name.unicodeScalars.map { String($0.value, radix: 16) }.joined()
    return try #require(SheetID(rawValue: "s-0000\(code)-0000-4000-8000-000000000000"))
}

@Test("The cell that has the keyboard in the open row keeps it while a point of it shows. Scrolled wholly out of sight it hands it to the row, once, which has it for the same sheet from then on, also when the cell is back, and says so")
func rowTakesTheKeyboardFromACellOutOfSight() throws {
    let first = try rowSheet("01"), tabs = try rowTabs("01", "02", "03", shown: "01")
    let cell = ViewRect(x: 10, y: 0, width: 148, height: 112)
    func visible(from x: Double) -> ViewRect { ViewRect(x: x, y: 0, width: 300, height: 112) }
    let nothing = ViewRect(x: 0, y: 0, width: 0, height: 0)
    var focus = RowFocus()
    /// Whether the row takes the keyboard as this much of it shows.
    func takes(at cell: ViewRect, _ visible: ViewRect) -> Bool { focus.follow(first, at: cell, visible: visible) }
    #expect(!takes(at: cell, visible(from: 84)) && !takes(at: cell, visible(from: 157)))
    #expect(focus.sheet == nil && focus.words(in: tabs, isInSight: true) == nil)
    // A row that is not laid out yet has nothing in sight.
    #expect(!takes(at: cell, nothing) && !takes(at: nothing, visible(from: 158)))

    #expect(takes(at: cell, visible(from: 158)))
    #expect(focus.sheet == first && focus.words(in: tabs, isInSight: false) == "01, 1 of 3, offscreen")
    #expect(!takes(at: cell, visible(from: 400)) && !takes(at: cell, visible(from: 0)))
    #expect(focus.sheet == first && focus.words(in: tabs, isInSight: true) == "01, 1 of 3")
}

@Test("A cell that gets the keyboard shows with what is asked for beside it once the row is scrolled for it, by no more than that takes and not past the ends of the row, so the row does not take the keyboard from it: from the points where AppKit's own scroll to it ends")
func rowScrollsNoFurtherThanTheCellTakes() throws {
    /// Where a row 6087 long, with 1111 of it showing from `x` on, is scrolled for the cell 148 wide at `cell`, with 24 on both sides.
    func offset(for cell: Double, from x: Double) -> Double {
        RowFocus.offset(
            showing: ViewRect(x: cell - 24, y: 0, width: 196, height: 88), visible: ViewRect(x: x, y: 0, width: 1111, height: 88), length: 6087)
    }
    // Measured on the row of 40 sheets in a window 1200 points wide.
    #expect(offset(for: 161, from: 700) == 137 && offset(for: 2897, from: 6000) == 2873)
    #expect(offset(for: 2897, from: 0) == 1958 && offset(for: 1073, from: 0) == 134)
    #expect(offset(for: 2897, from: 2500) == 2500)
    #expect(offset(for: 9, from: 700) == 0 && offset(for: 5937, from: 700) == 4976)

    let second = try rowSheet("02"), cell = ViewRect(x: 161, y: 0, width: 148, height: 88)
    var focus = RowFocus()
    let isTaken = focus.follow(second, at: cell, visible: ViewRect(x: offset(for: 161, from: 700), y: 0, width: 1111, height: 88))
    #expect(!isTaken && focus.sheet == nil)
}

@Test("The arrows go on from the sheet the row has the keyboard for, not from the one shown, also when another one came before both, and choose none; past an end they stay at it. Space shows that sheet, and Return does too, but for the one shown, whose name it has typed")
func keysGoOnFromTheSheetOfTheRow() throws {
    let before = try rowTabs("01", "02", "03", shown: "01")
    var focus = RowFocus()
    let cell = ViewRect(x: 158, y: 0, width: 148, height: 112)
    let isTaken = focus.follow(before[1].id, at: cell, visible: ViewRect(x: 306, y: 0, width: 300, height: 112))
    #expect(isTaken)

    let tabs = try rowTabs("0X", "01", "02", "03", shown: "01")
    #expect(focus.request(for: .step(1), in: tabs) == .focus(try rowSheet("03")))
    #expect(focus.request(for: .step(-1), in: tabs) == .focus(try rowSheet("01")))
    #expect(focus.request(for: .space, in: tabs) == .choose(try rowSheet("02")))
    #expect(focus.request(for: .return, in: tabs) == .choose(try rowSheet("02")))
    #expect(focus.request(for: .step(1), in: Array(tabs[...2])) == .focus(try rowSheet("02")))
    #expect(focus.request(for: .step(-1), in: Array(tabs[2...])) == .focus(try rowSheet("02")))
    let shown = try rowTabs("0X", "01", "02", "03", shown: "02")
    #expect(focus.request(for: .return, in: shown) == .edit(try rowSheet("02")))
    #expect(focus.request(for: .space, in: shown) == .choose(try rowSheet("02")))
    focus.leave()
    #expect(focus.request(for: .return, in: tabs) == nil)
}

@Test("When the sheet whose cell has the keyboard is gone, or the one the row has it for, the row has it for the sheet shown, whose name Return has typed; a sheet that stays keeps it, wherever it is among the others")
func rowKeepsTheKeyboardOfASheetThatIsGone() throws {
    let first = try rowSheet("01"), second = try rowSheet("02")
    let without = try rowTabs("01", "03", shown: "01"), moved = try rowTabs("02", "0X", "01", shown: "01")
    var focus = RowFocus()
    func reads(_ tabs: [SheetTab], _ focused: SheetID?) -> Bool { focus.read(tabs, focused: focused) }
    #expect(!reads(without, nil) && !reads(moved, second) && focus.sheet == nil)
    #expect(reads(without, second) && focus.sheet == first)
    #expect(focus.request(for: .return, in: without) == .edit(first))
    #expect(!reads(moved, nil) && focus.sheet == first)
    let last = try rowTabs("02", "03", shown: "03")
    #expect(reads(last, nil))
    #expect(try focus.request(for: .return, in: last) == .edit(rowSheet("03")))
}

@MainActor
@Test("A note 152 high on a picture 100 high keeps the window on its sheet as another one is chosen, and the board as it is. Given up, it leads nowhere. One that fits is written once, and then the other sheet shows")
func aNoteThatDoesNotFitKeepsTheSheet() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Step 2", "a.png=A")
    _ = try w.read()
    let (first, second) = (try w.sheet("Sheet 1"), try w.sheet("Step 2"))
    let before = try fileBytes(w.board + "/board.json")
    let picture = try #require(w.status.shownSheet?.rounds.first?.panels.first)
    var editing = BoardEditing()
    func begin(_ words: String) throws {
        let form = NoteForm(press: MarkPoint(x: 96, y: 4)!, panel: picture.id, space: SceneSize(width: 200, height: 100))
        let draft = editing.beginNote(form, in: w.status)
        try #require(draft).form.setText(words, for: .note)
    }
    try begin("A\nB")
    do throws(NoteDraft.Failure) {
        _ = try editing.go(to: .sheet(second), in: w.status)
        Issue.record("wrote a note 152 high on a picture 100 high")
    } catch {
        #expect(error.message
            == "The note is 104 × 152 pixels. The available space is 200 × 100 pixels. Change the width, size or words.")
    }
    #expect(editing.note != nil && w.status.shownSheet?.id == first)
    #expect(try fileBytes(w.board + "/board.json") == before)
    editing.discardNote()
    let given = editing.takeDestination()
    #expect(given == nil)

    try begin("A")
    guard case .write(let edit) = try editing.go(to: .sheet(second), in: w.status) else {
        Issue.record("a note that fits was not written")
        return
    }
    let early = editing.takeDestination()
    #expect(early == nil)
    let done = EditWrite(edit, on: URL(filePath: w.board), in: WindowID()).perform()
    editing.ended(done.edit, done.outcome, in: w.status)
    let (next, after) = (editing.takeDestination(), editing.takeDestination())
    #expect(next == .sheet(second) && after == nil)
    let revision = try #require(w.status.board).revision
    _ = try w.read()
    #expect(w.status.board?.revision == Revision(revision.value + 1))
    #expect(w.status.board?.sheets.map(\.marks.count) == [1, 0])
}

@Test("A line another program makes 3 wide on sheet Y, which has two pictures and does not show, puts the dot on its tab and has no picture of a sheet drawn again")
func aHiddenMarkDrawsNoPicture() throws {
    var w = try SheetWindow()
    try w.run("add", "w.tack", "--new-sheet", "Y", "a.png=A", "a.png=B")
    try w.mark("Y")
    _ = try w.read()
    let (first, second) = (try w.sheet("Sheet 1"), try w.sheet("Y"))
    _ = w.status.select(second, leaving: nil)
    _ = w.status.select(first, leaving: nil)
    #expect(w.tabs == [">Sheet 1", "Y"])
    var previews = SheetPreviews<String>()
    func drawn(_ picture: String) throws -> [SheetID] {
        previews.read(try #require(w.status.shown))
        var drawn: [SheetID] = []
        while drawn.count < 9, let request = previews.next(among: [first, second], size: SheetPreview.size) {
            previews.take(picture, for: request)
            drawn.append(request.sheet)
        }
        return drawn
    }
    #expect(try drawn("a").contains(second))
    try w.rewrite { sheets in
        sheets.map { sheet in
            let marks = (sheet["marks"] as? [[String: Any]] ?? []).map { $0.merging(["width": 3]) { $1 } }
            return sheet.merging(["marks": marks]) { $1 }
        }
    }
    #expect(try w.read() == .sheetKept)
    #expect(w.status.board?.sheets.last?.marks.map(\.shape).contains { if case .line(_, let stroke) = $0 { stroke.width.value == 3 } else { false } } == true)
    #expect(w.tabs == [">Sheet 1", "Y*"])
    #expect(try drawn("b") == [])
}

@Test("The keys 1 to 8 go to the first eight sheets in the order of the tabs, and the tabs of those say so")
func keysOfSheets() throws {
    let tabs = try rowTabs("01", "02", "03", "04", "05", "06", "07", "08", "09", shown: "02")
    #expect(SheetKeys.number(tabs).map(\.number) == [1, 2, 3, 4, 5, 6, 7, 8, nil])
    #expect(tabs.allSatisfy { $0.number == nil })
    let sheets = try ["01", "02", "03", "04", "05", "06", "07", "08"].map(rowSheet)
    #expect((1...8).map { SheetKeys.sheet($0, among: tabs) } == sheets)
    // Zoom to Fit has 9, and there is no third sheet of two.
    #expect(SheetKeys.sheet(9, among: tabs) == nil && SheetKeys.sheet(0, among: tabs) == nil)
    #expect(SheetKeys.sheet(3, among: Array(tabs.prefix(2))) == nil)
    // One sheet is shown already, and has nothing to say.
    let only = Array(tabs.prefix(1))
    #expect(SheetKeys.sheet(1, among: only) == nil && SheetKeys.number(only) == only)
}
