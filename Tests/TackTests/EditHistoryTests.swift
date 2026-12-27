import Foundation
@testable import TackCore
@testable import TackViewer
import Synchronization
import Testing

@Test("A label typed for a round that got another one on disk meanwhile is refused and stays to be copied, and the press beside its field that commits it reaches nothing else. An edit whose label is no longer on disk is not undone, however often it is tried, and skipping it forgets that one alone. Each edit is written once, whoever reads it first, and a close waits for it and is dropped with one refused")
func editsLeaveWhatOthersWrote() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 20, height: 10)
    for arguments in [["new", "b.tack"], ["add", "b.tack", "a.png"]] { try #require(try tack(arguments, in: folder).status == 0) }
    let file = folder.path("b.tack/board.json"), board = URL(filePath: folder.path("b.tack"))
    /// Writes the round's label at `revision`, as another program would.
    func write(_ label: String, at revision: Int) throws {
        var stored = try #require(try JSONSerialization.jsonObject(with: fileBytes(file)) as? [String: Any])
        var sheets = try #require(stored["sheets"] as? [[String: Any]])
        var rounds = try #require(sheets[0]["rounds"] as? [[String: Any]])
        rounds[0]["label"] = label
        sheets[0]["rounds"] = rounds
        (stored["sheets"], stored["revision"]) = (sheets, revision)
        try JSONSerialization.data(withJSONObject: stored).write(to: URL(filePath: file), options: .atomic)
    }
    func onDisk() throws -> String {
        let read = try BoardFolder.open(at: board).read()
        return "\(read.sheets[0].rounds[0].label?.text ?? "-") at \(read.revision)"
    }
    try write("A", at: 6)

    var routing = AppRouting(bench: false, store: DraftStore(root: folder.url.appending(path: "Drafts", directoryHint: .isDirectory)))
    var window: WindowID?
    for case .window(.resolve(let request, let url)) in routing.request(board) {
        let found = Resolution(url, drafts: routing.drafts)
        for case .window(.openBoard(let id, _, _, _, _)) in routing.resolved(request, found, active: true) { window = id }
    }
    let id = try #require(window)
    var status = BoardStatus()
    var editing = BoardEditing()
    func read() throws {
        _ = status.apply(.success(try readSnapshot(board.filePath)))
        editing.read(status)
    }
    try read()
    let round = BoardObject.round(try #require(status.shownSheet?.rounds[0].id))

    /// Makes the edit `commit` gives, asked to close meanwhile, and gives what the window says of it, what it offers, and
    /// whether it is asked to close again.
    func make(
        _ commit: BoardEditing.Commit, readFirst: Bool = false
    ) throws -> (says: String?, offers: [NewsOffer], closes: Bool) {
        guard case .write(let edit) = commit else {
            Issue.record("nothing to write: \(commit)")
            return (nil, [], false)
        }
        let effects = routing.edit(edit, on: id)
        guard effects.count == 1, case .edit(let write) = effects[0] else {
            Issue.record("not written: \(effects)")
            return (nil, [], false)
        }
        let (startsAnother, closing) = (routing.editsBoard(in: id), routing.close(id))
        #expect(!startsAnother && closing == .later([]))
        let completed = write.perform()
        if readFirst { try read() }
        var result: (says: String?, offers: [NewsOffer], closes: Bool) = (nil, [], false)
        for effect in routing.edited(completed) {
            switch effect {
            case .edited(let edit, let outcome, on: id): editing.ended(edit, outcome, in: status)
            case .window(.say(let news, on: id)): (result.says, result.offers) = (news.message, news.offers)
            case .closeAgain(id): result.closes = true
            default: Issue.record("\(effect)")
            }
        }
        let again = routing.edited(completed), starts = routing.editsBoard(in: id)
        #expect(again == [] && starts)
        return result
    }
    func typing(_ text: String) -> BoardEditing.Commit {
        editing.begin(round, in: status)
        editing.type(text)
        return editing.commit()
    }

    #expect(try make(typing("B")) == (nil, [], true))
    try read()
    let first = try #require(editing.history.next(.undo))
    #expect(try make(typing("C"), readFirst: true) == (nil, [], true))
    #expect(try onDisk() == "C at 8")
    #expect(editing.field == nil)
    let second = try #require(editing.history.next(.undo))
    #expect(second != first)

    // The window hears of D only after the press on the button of the sheet shown, which is beside the field.
    editing.begin(round, in: status)
    #expect(editing.field?.text == "C")
    editing.type("E")
    try write("D", at: 9)
    let isTaken = editing.press(passes: false)
    #expect(isTaken && editing.takesMouse)
    let commit = editing.go(to: .allSheets)
    #expect(try make(commit) == ("The label changed. Copy your text or press Escape.", [], false))
    _ = editing.release()
    #expect(!editing.takesMouse)
    try read()
    #expect(editing.field?.text == "E")
    #expect(try onDisk() == "D at 9")

    editing.cancel()
    let (destination, isTakenAfter) = (editing.takeDestination(), editing.press(passes: false))
    #expect(editing.field == nil && destination == nil && !isTakenAfter)
    let refused = ("Can’t undo because the board changed.", [NewsOffer.cancel, .skip(.undo, second)], false)
    #expect(try make(editing.step(.undo, in: status)) == refused)
    #expect(try make(editing.step(.undo, in: status)) == refused)
    #expect(try onDisk() == "D at 9")
    #expect(editing.history.next(.undo) == second)
    editing.skip(.undo, of: second)
    #expect(editing.history.next(.undo) == first && editing.history.next(.redo) == nil)
}

@Test("After an edit that may have landed nothing is written until the board is read again: at a later revision, or from the start. A reading that fails settles nothing. The edit then counts as made when its label is there, also while another label is typed, and that one is typed on")
func editsThatMayHaveLandedFreezeTheRest() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 20, height: 10)
    for arguments in [["new", "b.tack"], ["add", "b.tack", "a.png"]] { try #require(try tack(arguments, in: folder).status == 0) }
    let board = URL(filePath: folder.path("b.tack"))
    var status = BoardStatus()
    var editing = BoardEditing()
    func read(_ reading: Result<BoardSnapshot, TackError>) {
        _ = status.apply(reading)
        editing.read(status)
    }
    read(.success(try readSnapshot(board.filePath)))
    let shown = try #require(status.shownSheet)
    let (round, picture) = (BoardObject.round(shown.rounds[0].id), BoardObject.picture(shown.rounds[0].panels[0].id))
    func typing(_ text: String, for object: BoardObject) -> BoardEditing.Commit {
        editing.begin(object, in: status)
        editing.type(text)
        return editing.commit()
    }
    func change(_ commit: BoardEditing.Commit) throws -> BoardEdit {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "\(commit)") }
        return edit
    }

    // It did not land.
    let lost = try change(typing("Red", for: round))
    editing.ended(lost, .failure(.mayHaveLanded), in: status)
    let frozen = BoardEditing.Commit.refused(.notEdited(lost, .mayHaveLanded))
    #expect(editing.commit() == frozen)
    read(.success(try readSnapshot(board.filePath)))
    #expect(editing.commit() == frozen)
    editing.reread()
    read(.failure(.boardNotFound(path: board.filePath)))
    #expect(editing.commit() == frozen)
    read(.success(try readSnapshot(board.filePath)))
    #expect(editing.field?.text == "Red" && editing.history.next(.undo) == nil)

    // It landed, and another label is typed by the time that is known.
    let landed = try change(editing.commit())
    #expect(landed == lost)
    editing.ended(landed, .failure(.mayHaveLanded), in: status)
    editing.cancel()
    editing.begin(picture, in: status)
    editing.type("Before")
    guard case .success = landed.perform(on: board) else {
        Issue.record("not written")
        return
    }
    read(.success(try readSnapshot(board.filePath)))
    #expect(editing.field?.text == "Before" && editing.field?.object == picture)
    #expect(editing.history.next(.undo)?.change == landed.change)
    let next = try change(editing.commit())
    guard case .success(let written) = next.perform(on: board) else {
        Issue.record("not written")
        return
    }
    editing.ended(next, .success(written), in: status)
    #expect(editing.field == nil && editing.history.next(.undo)?.change == next.change)
}

/// A board on disk, the window that shows it, and what is edited by hand there.
private struct EditedBoard {
    let folder: TemporaryFolder
    let url: URL
    var status = BoardStatus()
    var selection = BoardSelection()
    var editing = BoardEditing()

    /// Makes b.tack with the rounds `rounds` has, each a list of images by name, all of this size.
    init(_ rounds: [String]..., width: Int = 20, height: Int = 10) throws {
        folder = try TemporaryFolder()
        url = URL(filePath: folder.path("b.tack"))
        for (shade, name) in ["a.png", "b.png", "c.png", "d.png"].enumerated() {
            try writeImage(folder.path(name), width: width, height: height, shade: shade + 1)
        }
        try run("new", "b.tack")
        for round in rounds { try run(["add", "b.tack"] + round) }
        try read()
    }

    func run(_ arguments: String...) throws { try run(arguments) }

    func run(_ arguments: [String]) throws {
        let command = try tack(arguments, in: folder)
        try #require(command.status == 0, "\(arguments): \(command.stderr)")
    }

    /// The board on disk.
    func onDisk() throws -> Board { try BoardFolder.open(at: url).read() }

    var bytes: Data { get throws { try fileBytes(folder.path("b.tack/board.json")) } }

    /// The window reads the board.
    mutating func read() throws {
        _ = status.apply(.success(try readSnapshot(url.filePath)))
        editing.read(status)
        selection.read(status.shownSheet, in: status.shown?.folderID)
    }

    /// Adds a line on `on`, "board" or a picture's id, and gives its id. `sheet` names the sheet of a board with several.
    func ink(_ on: String, of sheet: String? = nil) throws -> MarkID {
        let line: [String: Any] = ["op": "create", "type": "line", "on": on, "from": [1, 1], "to": [9, 9]]
        try JSONSerialization.data(withJSONObject: ["revision": onDisk().revision.value, "ops": [line]] as [String: Any])
            .write(to: folder.url.appending(path: "ink.json"))
        try run(["mark", "b.tack"] + (sheet.map { ["--sheet", $0] } ?? []) + ["ink.json"])
        return try #require(onDisk().sheets.first { sheet == nil || $0.name.rawValue == sheet }?.marks.last).id
    }

    /// Writes `rounds` as the first sheet's at the revision after, as another program would.
    func write(_ rounds: [Round]) throws {
        let board = try onDisk()
        let next = Board(revision: Revision(board.revision.value + 1), rounds: rounds, marks: board.marks)
        try BoardFile.encode(next).write(to: url.appending(path: "board.json"), options: .atomic)
    }

    /// Makes the edit of `commit` as the window has it made, and gives what the window says once it is refused.
    mutating func make(_ commit: BoardEditing.Commit) throws -> WindowNews? {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "nothing to write: \(commit)") }
        let completed = EditWrite(edit, on: url, in: WindowID()).perform()
        editing.ended(completed.edit, completed.outcome, in: status)
        guard case .failure(let refusal) = completed.outcome else { return nil }
        return completed.edit.news(of: refusal)
    }

    mutating func step(_ step: HistoryStep) throws -> WindowNews? { try make(editing.step(step, in: status)) }

    /// The sheet shown as a frame has it at one point per pixel, the board's corner in the view's.
    var drawn: DrawnBoard {
        DrawnBoard(
            layout: BoardLayout(rounds: status.shownSheet?.rounds ?? []), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
            viewport: Viewport(size: ViewSize(width: 1000, height: 700), backingScale: 1))
    }

    /// The button goes down at (`x`, `y`) of the board.
    mutating func press(_ x: Double, _ y: Double, _ key: PressKey = .none) {
        selection.press(at: ViewPoint(x: x, y: y), in: drawn, holding: key, clicks: 1)
    }

    /// A click on the picture labelled `label`, near its corner.
    mutating func click(_ label: String, _ key: PressKey = .none) throws {
        let image = try #require(drawn.layout.placements.first { $0.panel.label == label }).imageFrame
        press(image.minX + 9, image.minY + 5, key)
        selection.release(at: ViewPoint(x: image.minX + 9, y: image.minY + 5), in: drawn)
    }

    /// What deleting what is selected is.
    func deletion() throws -> BoardEditing.Deletion { try #require(editing.deletion(of: selection, in: status)) }
}

@Test("A round is deleted only as it was when the question was asked: a mark put on one of its pictures meanwhile refuses it. Deleted, it takes the marks on its pictures along, and undone it comes back between the rounds and the marks it was between, before what was added since")
func deletedRoundComesBackInItsPlace() throws {
    var w = try EditedBoard(["a.png"], ["b.png=B", "c.png"])
    let below = try w.ink("board"), m = try w.ink(try w.onDisk().rounds[1].panels[0].id.rawValue), above = try w.ink("board")
    try w.read()
    let second = try w.onDisk().rounds[1]
    w.selection.select(second.id)
    let asked = try w.deletion()
    #expect(asked.question == "Delete 2 pictures and 1 attached mark?")
    let n = try w.ink(second.panels[1].id.rawValue)
    let before = try w.bytes
    #expect(try w.make(w.editing.make(asked))?.message == "The pictures or marks changed. Review them again.")
    #expect(try w.bytes == before && w.editing.history.next(.undo) == nil)
    try w.read()
    #expect(w.selection.round == second.id)

    let whole = try w.onDisk()
    let again = try w.deletion()
    #expect(again.question == "Delete 2 pictures and 2 attached marks?")
    #expect(try w.make(w.editing.make(again)) == nil)
    try w.read()
    #expect(try w.onDisk().rounds == [whole.rounds[0]] && w.onDisk().marks.map(\.id) == [below, above])
    #expect(w.selection.isEmpty)

    try w.run("add", "b.tack", "d.png")
    let third = try #require(try w.onDisk().rounds.last)
    try w.read()
    #expect(try w.step(.undo) == nil)
    let undone = try w.onDisk()
    #expect(undone.rounds == whole.rounds + [third])
    #expect(undone.marks == whole.marks && undone.marks.map(\.id) == [below, m, above, n])
}

/// What another program does to a board of A and C, between which B was deleted.
private enum Meddling: CaseIterable {
    case nothing, reverse, reuseID, otherBytes
}

@Test("A picture alone in its deletion goes with no question. It comes back between the pictures it was between, and does not when those changed places, when its id is on the board elsewhere or when its image has other bytes: nothing is written then, and it can still be undone", arguments: Meddling.allCases)
private func deletedPictureComesBackOnlyAsItWas(meddling: Meddling) throws {
    var w = try EditedBoard(["a.png=A", "b.png=B", "c.png=C"])
    let round = try w.onDisk().rounds[0], b = round.panels[1]
    try BoardFile.encode(Board(revision: Revision(8), rounds: [round], marks: []))
        .write(to: w.url.appending(path: "board.json"), options: .atomic)
    try w.read()
    w.selection.select(.picture(b.id))
    let deletion = try w.deletion()
    #expect(deletion.question == nil)
    #expect(try w.make(w.editing.make(deletion)) == nil)
    let left = try w.onDisk()
    #expect(left.revision == Revision(9) && left.rounds[0].panels == [round.panels[0], round.panels[2]])
    let entry = try #require(w.editing.history.next(.undo))

    func with(_ panels: [Panel], id: RoundID = round.id) throws -> Round {
        try #require(Round(id: id, columns: round.columns, panels: panels))
    }
    switch meddling {
    case .nothing: break
    case .reverse: try w.write([with(left.rounds[0].panels.reversed())])
    case .reuseID: try w.write([left.rounds[0], with([b], id: .generate())])
    case .otherBytes: try Data("other bytes".utf8).write(to: URL(filePath: w.folder.path("b.tack/\(b.image.path)")))
    }
    try w.read()
    let before = try w.bytes
    let news = try w.step(.undo)
    if meddling == .nothing {
        #expect(news == nil)
        #expect(try w.onDisk().rounds == [round])
        #expect(w.editing.history.next(.undo) == nil && w.editing.history.next(.redo) == entry)
    } else {
        #expect(news?.message == "Can’t undo because the board changed.")
        #expect(news?.offers == [.cancel, .skip(.undo, entry)])
        #expect(try w.bytes == before)
        #expect(w.editing.history.next(.undo) == entry && w.editing.history.next(.redo) == nil)
    }
}

@Test("A picture let go before another one goes there also when a picture that the window did not read yet was added to the end meanwhile, and one let go at the end stays where it is then. Once the window reads that one while the button is down, the press is over and nothing moves")
func dropsGoByWhatWasOnTheScreen() throws {
    // The images are 20 wide at 0, 100 and 200, below a band of 48: 215 is right of the middle of C, 150 between B and C.
    for (x, order, says) in [(215.0, "ABCD", "The order changed. Move again."), (150, "BACD", nil)] {
        for isReadFirst in [false, true] {
            var w = try EditedBoard(["a.png=A", "b.png=B", "c.png=C"])
            let round = try w.onDisk().rounds[0], c = round.panels[2]
            w.selection.select(.picture(c.id))
            w.press(10, 53)
            _ = w.selection.drag(to: ViewPoint(x: x, y: 53), in: w.drawn)
            let d = Panel(id: .generate(), label: "D", image: c.image, size: c.size)
            try w.write([#require(Round(id: round.id, columns: round.columns, panels: round.panels + [d]))])
            let drawn = w.drawn
            if isReadFirst { try w.read() }
            let move = w.selection.drop(at: ViewPoint(x: x, y: 53), in: drawn, over: .board)
            #expect((move == nil) == isReadFirst)
            if let move { #expect(try w.make(w.editing.make(move))?.message == says) }
            w.selection.release(at: ViewPoint(x: x, y: 53), in: drawn)
            #expect(try w.onDisk().rounds[0].panels.compactMap(\.label).joined() == (isReadFirst ? "ABCD" : order))
            #expect(w.selection.pictures == [isReadFirst ? c.id : round.panels[0].id])
            #expect(try w.onDisk().revision == Revision(isReadFirst || says != nil ? 2 : 3))
        }
    }
}

@Test("A picture on its way to another sheet that gets a mark meanwhile, which the window did not read yet, stays where it is with the mark, and the other sheet as it was")
func pictureWithAMarkNobodySawStays() throws {
    var w = try EditedBoard(["a.png=A", "b.png=B"])
    try w.run("add", "b.tack", "--new-sheet", "Y", "d.png=D")
    try w.read()
    w.press(10, 53)
    _ = w.selection.drag(to: ViewPoint(x: 400, y: 300), in: w.drawn)
    let a = try #require(w.status.shownSheet?.rounds[0].panels[0]).id
    let m = try w.ink(a.rawValue, of: "Sheet 1")
    let before = try w.onDisk(), y = try #require(w.status.board?.sheets.last)
    let dropped = w.selection.drop(at: ViewPoint(x: 400, y: 300), in: w.drawn, over: .sheet(y, name: y.name))
    let move = try #require(dropped)
    #expect(try w.make(w.editing.make(move))?.message == "The pictures or marks changed. Review them again.")
    #expect(try w.onDisk() == before && before.sheets[0].marks.map(\.id) == [m] && before.sheets[0].marks[0].panel == a)
    #expect(w.editing.history.next(.undo) == nil)
}

@Test("The pictures selected, picked in whatever order, go in reading order into a round of their own right below the first one they were in, or in its place when that keeps none, with no label and the columns it is largest with in the window. The other rounds keep all else they have, and the marks stay on their pictures. Undone, the rounds they came from are as they were with their labels, and the picture that led leads")
func picturesGetARoundOfTheirOwn() throws {
    var w = try EditedBoard(["a.png=P"], ["a.png=A", "b.png=B"], ["-c", "5", "c.png=C", "d.png=D"], ["a.png=E"], width: 200, height: 100)
    let pair = LabelChange(.round(try w.onDisk().rounds[1].id), on: .initial, from: nil, to: BoardLabel("Pair"))
    _ = try BoardFolder.open(at: w.url).make(.label(pair))
    let line = try w.ink(w.onDisk().rounds[2].panels[1].id.rawValue)
    try w.read()
    let before = try w.onDisk(), rounds = before.rounds
    try w.click("D")
    for label in ["B", "A"] { try w.click(label, .command) }
    let selected = w.selection.kept
    #expect(w.selection.summary == "Picture 2 of 6, A, 3 selected")

    let commit = w.editing.make(try #require(w.selection.roundOfPictures(in: view(leaving: 480, 376))))
    guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "nothing to write: \(commit)") }
    #expect(edit.announcement == "Moved 3 pictures to a round of their own")
    #expect(try w.make(commit) == nil)
    let after = try w.onDisk(), made = after.rounds[1]
    #expect(after.rounds.map { $0.panels.map { $0.label ?? "-" }.joined() } == ["P", "ABD", "C", "E"])
    #expect(made.label == nil && made.columns.value == 2 && !rounds.contains { $0.id == made.id })
    #expect(after.rounds[2].id == rounds[2].id && after.rounds[2].columns.value == 5 && [after.rounds[0], after.rounds[3]] == [rounds[0], rounds[3]])
    #expect(after.sheets[0].marks == before.sheets[0].marks && after.sheets[0].marks.map(\.id) == [line])
    #expect(after.revision == Revision(before.revision.value + 1))

    let entry = try #require(w.editing.history.next(.undo))
    #expect(entry.before == selected && entry.after == .init(.round(made.id)))
    #expect(try w.step(.undo) == nil)
    try w.read()
    #expect(try w.onDisk().sheets == before.sheets && w.onDisk().rounds[1].label?.text == "Pair")
    w.selection.restore(entry.before)
    #expect(w.selection.summary == "Picture 2 of 6, A, 3 selected")
}

@Test("The pictures selected get a round of their own only while the rounds they are in are as they were on the screen, with the marks on the pictures and the same round right below the first: otherwise nothing is written. What others did elsewhere on the board does not matter", arguments: [
    ("BD", "a label elsewhere and a round at the end", nil), ("BD", "a picture at the end of CD", "order"), ("BD", "other columns for CD", "order"),
    ("BD", "a round below AB", "order"), ("E", "a round at the end", "order"), ("AB", "a label for AB", "pictures or marks"),
    ("BD", "a line on D", "pictures or marks"),
] as [(String, String, String?)])
func roundOfPicturesIsMadeAsItWasSeen(pictures: String, meddling: String, changed: String?) throws {
    var w = try EditedBoard(["a.png=P"], ["a.png=A", "b.png=B"], ["c.png=C", "d.png=D"], ["a.png=E"])
    let rounds = try w.onDisk().rounds
    for label in pictures { try w.click(String(label), .command) }
    #expect(w.selection.pictures.count == pictures.count)
    let move = try #require(w.selection.roundOfPictures(in: view(leaving: 480, 376)))

    func round(_ round: Round, label: String? = nil, columns: Int? = nil, adding panels: [Panel] = []) throws -> Round {
        try #require(Round(
            id: round.id, label: label.flatMap(BoardLabel.init) ?? round.label, columns: columns.flatMap(ColumnCount.init) ?? round.columns,
            panels: round.panels + panels))
    }
    let picture = Panel(id: .generate(), label: nil, image: rounds[0].panels[0].image, size: rounds[0].panels[0].size)
    let other = try #require(Round(id: .generate(), columns: ColumnCount(1)!, panels: [picture]))
    let (p, ab, cd, e) = (rounds[0], rounds[1], rounds[2], rounds[3])
    switch meddling {
    case "a label elsewhere and a round at the end": try w.write([round(p, label: "First"), ab, cd, e, other])
    case "a picture at the end of CD": try w.write([p, ab, round(cd, adding: [picture]), e])
    case "other columns for CD": try w.write([p, ab, round(cd, columns: 1), e])
    case "a round below AB": try w.write([p, ab, other, cd, e])
    case "a round at the end": try w.write([p, ab, cd, e, other])
    case "a label for AB": try w.write([p, round(ab, label: "Pair"), cd, e])
    default: _ = try w.ink(cd.panels[1].id.rawValue)
    }
    let before = try w.bytes
    #expect(try w.make(w.editing.make(move))?.message == changed.map { "The \($0) changed. Make the round again." })
    if changed == nil {
        #expect(try w.onDisk().rounds.map { $0.panels.map { $0.label ?? "-" }.joined() } == ["P", "A", "BD", "C", "E", "-"])
    } else {
        #expect(try w.bytes == before && w.editing.history.next(.undo) == nil)
    }
}

@Test("The label of a round made of the pictures selected is asked for once: when its write is done and the window shows it, whichever comes first, and not when something else is selected by then. The label is an edit of its own, undone before the round is, and the round made again asks for none", arguments: [
    (isReadFirst: true, isLeft: false), (false, false), (false, true),
])
func roundOfPicturesAsksForItsLabelOnce(isReadFirst: Bool, isLeft: Bool) throws {
    var w = try EditedBoard(["a.png=A", "b.png=B", "c.png=C", "d.png=D"], ["a.png=E", "b.png=F"], width: 200, height: 100)
    _ = try w.ink(w.onDisk().rounds[1].panels[1].id.rawValue)
    try w.read()
    let before = try w.onDisk()
    #expect(before.revision == Revision(3))
    try w.click("F")
    try w.click("B", .command)
    let selected = w.selection.kept
    /// What the window is to have a label typed for, each time it shows the board.
    var asked: [RoundID?] = []
    func ask() { asked.append(w.editing.takeRoundToName(in: w.status, selected: w.selection.kept)) }
    /// Makes `commit` as the window does, which can hear of the board from the watcher first.
    func make(_ commit: BoardEditing.Commit) throws {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "nothing to write: \(commit)") }
        let completed = EditWrite(edit, on: w.url, in: WindowID()).perform()
        if isReadFirst {
            try w.read()
            ask()
        }
        if isLeft { w.selection.selectAll() }
        w.editing.ended(completed.edit, completed.outcome, in: w.status)
        _ = w.status.take(try completed.outcome.get())
        w.selection.read(w.status.shownSheet, in: w.status.shown?.folderID)
        ask()
        if isLeft { w.selection.restore(selected) }
        try w.read()
        ask()
    }

    try make(w.editing.make(try #require(w.selection.roundOfPictures(in: view(leaving: 480, 300)))))
    let after = try w.onDisk(), made = after.rounds[1]
    #expect(after.revision == Revision(4) && after.rounds.map { $0.panels.map { $0.label ?? "-" }.joined() } == ["ACD", "BF", "E"])
    #expect(made.columns.value == 2 && made.label == nil)
    #expect(asked == (isReadFirst ? [nil, made.id, nil] : isLeft ? [nil, nil] : [made.id, nil]))
    guard !isLeft else { return }

    asked = []
    w.selection.select(made.id)
    w.editing.begin(.round(made.id), in: w.status)
    #expect(w.editing.field?.text == "" && w.selection.rounds[1].place == "Round 2")
    if isReadFirst {
        w.editing.cancel()
        #expect(try w.editing.field == nil && w.onDisk() == after)
        return
    }
    w.editing.type("Pair")
    try make(w.editing.commit())
    #expect(try w.onDisk().revision == Revision(5) && w.onDisk().rounds[1].label?.text == "Pair")
    let (grouped, whole) = ("Round 2 of 3, 2 pictures, selected", "Picture 2 of 6, B, 2 selected")
    for (step, revision, rounds, says) in [
        (HistoryStep.undo, Revision(6), after.rounds, grouped), (.undo, Revision(7), before.rounds, whole), (.redo, Revision(8), after.rounds, grouped),
    ] {
        let entry = try #require(w.editing.history.next(step))
        try make(w.editing.step(step, in: w.status))
        #expect(try w.onDisk().revision == revision && w.onDisk().rounds == rounds)
        w.selection.restore(step == .undo ? entry.before : entry.after)
        #expect(w.selection.summary == says)
    }
    #expect(asked.allSatisfy { $0 == nil })
}

@Test("The Picture menu offers to move what is selected before each picture that stays and to the end of each round, on a sheet of several rounds under the name of each, and leaves out no place where it is already but has that one off. Moved, undone and moved again, the pictures stay selected, and the same one leads. A round goes before another one, and what is moved to another sheet by its name")
func movesChosenFromTheMenu() throws {
    var w = try EditedBoard(["a.png=A", "b.png=B", "c.png", "d.png=D"], ["a.png"])
    let (first, second) = (try w.onDisk().rounds[0], try w.onDisk().rounds[1])
    func titles(_ choices: MoveChoices) -> [[String]] {
        choices.groups.map { [$0.title ?? "-"] + $0.choices.map { ($0.isOffered ? "" : "off: ") + $0.title } }
    }
    w.selection.select(.picture(first.panels[1].id))
    #expect(titles(try #require(w.selection.places)) == [
        ["Round 1", "Picture 1, A", "off: Picture 3", "Picture 4, D", "End of Round 1"], ["Round 2", "Picture 5", "End of Round 2"],
    ])
    w.press(310, 53, .command)
    w.selection.release(at: ViewPoint(x: 310, y: 53), in: w.drawn)
    #expect(w.selection.summary == "Picture 4 of 5, D, 2 selected")
    let places = try #require(w.selection.places)
    let choice = places.groups[0].choices[0]
    #expect([choice.title, choice.spoken] == ["Picture 1, A", "Move 2 pictures before Picture 1, A"])
    #expect(places.groups[1].choices[1].spoken == "Move 2 pictures to the end of Round 2")

    guard case .write(let edit) = w.editing.make(try #require(places.move(choice))) else { throw TackError.boardNotFound(path: "nothing to write") }
    #expect(edit.announcement == "Moved 2 pictures before Picture 1, A")
    #expect(try w.make(.write(edit)) == nil)
    let moved = [first.panels[1], first.panels[3], first.panels[0], first.panels[2]]
    for (step, panels, says) in [
        (nil, moved, "Picture 2 of 5, D, 2 selected"), (HistoryStep.undo, first.panels, "Picture 4 of 5, D, 2 selected"),
        (.redo, moved, "Picture 2 of 5, D, 2 selected"), (.undo, first.panels, "Picture 4 of 5, D, 2 selected"),
    ] {
        if let step {
            let entry = try #require(w.editing.history.next(step))
            w.selection.clear()
            #expect(try w.step(step) == nil)
            try w.read()
            w.selection.restore(step == .undo ? entry.before : entry.after)
        } else {
            try w.read()
        }
        #expect(try w.onDisk().rounds.map(\.panels) == [panels, second.panels])
        #expect(w.selection.summary == says)
    }

    w.selection.select(second.id)
    #expect(titles(try #require(w.selection.places)) == [["-", "Round 1", "off: End of Sheet"]])
    let round = try #require(w.selection.places)
    #expect(round.groups[0].choices[0].spoken == "Move Round 2, 1 picture, before Round 1")
    let up = try #require(round.move(round.groups[0].choices[0]))
    #expect(try w.make(w.editing.make(up)) == nil)
    #expect(try w.onDisk().rounds == [second, first])

    try w.run("add", "b.tack", "--new-sheet", "Y", "d.png")
    try w.read()
    let board = try #require(w.status.board)
    let sheets = try #require(w.selection.sheets(among: w.status.tabs, of: board))
    #expect(titles(sheets) == [["-", "Y"]] && sheets.groups[0].choices[0].spoken == "Move Round 1, 1 picture, to sheet Y")
}

/// A view with this much of it left beside the sheets, below the title row and inside the margin of Zoom to Fit.
private func view(leaving width: Double, _ height: Double) -> Viewport {
    Viewport(size: ViewSize(width: width + 172, height: height + 80), backingScale: 1, coveredTop: 40, coveredLeft: 132)
}

@Test("Repack Round gives the round of the picture that leads the columns it is largest with in the window then, as one edit that leaves everything selected as it was, and writes nothing when the round has those. Undone, the round has the columns it had, more than it has pictures, and made again those chosen then, whatever size the window has by now")
func repackedRoundKeepsWhatWasChosen() throws {
    var w = try EditedBoard(["a.png=A", "b.png=B", "c.png=C", "d.png=D"], width: 200, height: 100)
    let round = try w.onDisk().rounds[0]
    func with(columns: Int) throws -> [Round] { [try #require(Round(id: round.id, columns: ColumnCount(columns)!, panels: round.panels))] }
    try BoardFile.encode(Board(revision: Revision(7), rounds: with(columns: 7), marks: [])).write(to: w.url.appending(path: "board.json"), options: .atomic)
    try w.read()
    w.selection.selectAll()
    w.selection.move(.right, extending: false)
    let selected = w.selection.kept

    let repack = try #require(w.selection.repack(in: view(leaving: 480, 376)))
    let commit = w.editing.make(repack)
    guard case .write(let edit) = commit else { return #expect(Bool(false), "nothing to write: \(commit)") }
    #expect(edit.announcement == "Repacked Round 1 in 2 columns")
    #expect(try w.make(commit) == nil)
    try w.read()
    #expect(try w.onDisk().rounds == with(columns: 2) && w.onDisk().revision == Revision(8))
    #expect(w.selection.kept == selected && w.selection.summary == "Picture 2 of 4, B, 1 selected")
    let bytes = try w.bytes, entry = try #require(w.editing.history.next(.undo))
    #expect(entry.before == selected && entry.after == selected)
    #expect(w.selection.repack(in: view(leaving: 480, 376)) == nil)
    #expect(try w.bytes == bytes && w.editing.history.next(.undo) == entry)

    // The window is narrow now: one column is the largest in it.
    #expect(w.selection.repack(in: view(leaving: 360, 624)) != nil)
    #expect(try w.step(.undo) == nil)
    try w.read()
    #expect(try w.onDisk().rounds == with(columns: 7) && w.onDisk().revision == Revision(9))
    #expect(w.editing.history.next(.undo) == nil)
    #expect(try w.step(.redo) == nil)
    #expect(try w.onDisk().rounds == with(columns: 2) && w.onDisk().revision == Revision(10))
}

@Test("A round that got other columns from another program since the window read it is not repacked: the board stays as that one wrote it, and there is nothing to undo")
func repackSparesColumnsNobodySaw() throws {
    var w = try EditedBoard(["a.png", "b.png", "c.png", "d.png"], width: 200, height: 100)
    let round = try w.onDisk().rounds[0]
    #expect(round.columns.value == 4)
    w.selection.select(round.id)
    let repack = try #require(w.selection.repack(in: view(leaving: 480, 376)))
    try w.write([#require(Round(id: round.id, columns: ColumnCount(3)!, panels: round.panels))])
    let before = try w.bytes
    #expect(try w.make(w.editing.make(repack))?.message == "The round changed. Repack it again.")
    #expect(try w.bytes == before && w.onDisk().rounds[0].columns.value == 3)
    #expect(w.editing.history.next(.undo) == nil)
}

@Test("A picture that got a mark since it came back is not deleted again: both stay")
func redoSparesAMarkedPicture() throws {
    var w = try EditedBoard(["a.png", "b.png"])
    let b = try w.onDisk().rounds[0].panels[1].id
    w.selection.select(.picture(b))
    #expect(try w.make(w.editing.make(w.deletion())) == nil)
    try w.read()
    #expect(try w.step(.undo) == nil)
    let m = try w.ink(b.rawValue)
    try w.read()
    let (before, entry) = (try w.bytes, w.editing.history.next(.redo))
    #expect(try w.step(.redo)?.message == "Can’t redo because the board changed.")
    #expect(try w.bytes == before)
    #expect(try w.onDisk().rounds[0].panels.map(\.id).contains(b) && w.onDisk().marks.map(\.id) == [m])
    #expect(entry != nil && w.editing.history.next(.redo) == entry)
}

@Test("Images dropped on a saved board go after a round that another program added while they were being stored, and are one edit, also when the window read them before it heard of the add: undone once, they go and the other round stays, and made again they are the same round")
func imagesDroppedOnASavedBoardAreOneEdit() throws {
    var w = try EditedBoard(["c.png"])
    let c = try w.onDisk().rounds[0]
    try BoardFile.encode(Board(revision: Revision(7), rounds: [], marks: [])).write(to: w.url.appending(path: "board.json"), options: .atomic)
    try w.read()
    let folder = try #require(w.status.shown?.folderID)
    let images = ["a.png", "b.png"].map { ImportRequest(source: w.folder.url.appending(path: $0), label: nil) }
    let write = RoundWrite(Drop(images, on: .initial), in: folder, on: w.url, in: WindowID())

    let holder = LockHolder(try BoardFolder.open(at: w.url))
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let completed = Mutex<CompletedRound?>(nil)
    let ended = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        let added = write.perform()
        completed.withLock { $0 = added }
        ended.signal()
    }
    try waitForStoredImages(3, in: w.folder.path("b.tack/images"))
    try w.write([c])
    holder.release.signal()
    #expect(ended.wait(timeout: .now() + 60) == .success)

    try w.read()
    #expect(w.editing.history.next(.undo) == nil)
    let outcome = try #require(completed.withLock { $0 }).outcome
    w.editing.added(outcome, in: folder, status: w.status)
    try w.read()
    let added = try w.onDisk()
    #expect(added.revision == Revision(9) && added.rounds.count == 2 && added.rounds[0] == c)
    let ab = try #require(added.rounds.last)
    #expect(ab.id == write.drop.round && ab.columns.value == 2)
    #expect(try ab.panels.map { try fileBytes(w.folder.path("b.tack/\($0.image.path)")) } == ["a.png", "b.png"].map { try fileBytes(w.folder.path($0)) })

    #expect(try w.step(.undo) == nil)
    try w.read()
    #expect(try w.onDisk().revision == Revision(10) && w.onDisk().rounds == [c])
    #expect(w.editing.history.next(.undo) == nil)
    #expect(try w.step(.redo) == nil)
    #expect(try w.onDisk().revision == Revision(11) && w.onDisk().rounds == [c, ab])
}

@Test("When the disk fails just after images dropped on a saved board were written, the board is read again at once: they are one edit when they are there as they were put, and otherwise nothing is written until the window reads the board again. They are never offered to be added again")
func imagesThatMayHaveLandedAreReadAgain() throws {
    for isTakenOff in [false, true] {
        var w = try EditedBoard(["c.png"])
        try BoardFile.encode(Board(revision: Revision(7), rounds: w.onDisk().rounds, marks: []))
            .write(to: w.url.appending(path: "board.json"), options: .atomic)
        try w.read()
        let folder = try #require(w.status.shown?.folderID)
        let board = try BoardFolder.open(at: w.url)
        let images = [ImportRequest(source: w.folder.url.appending(path: "a.png"), label: nil)]
        let flush = TackError.io(operation: "flush", path: board.path, errno: EIO)
        let id = RoundID.generate()
        let put = Result { () throws(RoundNotPut) in
            try board.putRound(id, to: .initial, in: folder) { root, check, onAppend throws(TackError) in
                let added = try board.addRound(
                    images, columns: ColumnCount(1)!, id: id, to: .sheet(.id(.initial)), in: root, recording: nil,
                    checking: check, onAppend: onAppend)
                if isTakenOff { _ = try board.make(.taking(SheetPieces(round: id, on: added.board)!), in: folder) }
                throw flush
            }
        }
        let outcome = RoundOutcome(put, on: w.url, in: folder)
        #expect(try w.onDisk().revision == Revision(isTakenOff ? 9 : 8))
        w.editing.added(outcome, in: folder, status: w.status)
        let news = outcome.news
        if isTakenOff {
            #expect(news.message == "The images may have been added. Reload before trying again.")
            #expect(news.offers == [.reload] && news.kind == .failure)
            #expect(w.editing.isInDoubt && w.editing.history.next(.undo) == nil)
            #expect(w.editing.refusesImages == news)
        } else {
            #expect(news.message == "The images were added, but an error followed.")
            #expect(news.details == "\(flush.message)." && news.offers == [])
            #expect(!w.editing.isInDoubt)
        }
        try w.read()
        #expect(!w.editing.isInDoubt && w.editing.refusesImages == nil)
        #expect(w.editing.history.next(.undo)?.change == (isTakenOff ? nil : .putting(try #require(SheetPieces(round: id, on: w.onDisk())))))
        guard !isTakenOff else { continue }
        #expect(try w.step(.undo) == nil)
        #expect(w.editing.history.next(.undo) == nil)
    }
}

@MainActor
@Test("A note typed over one that says disk by revision 8 is not written until the person saw that, nor when the note says later at 9 by the time it is: the window goes nowhere, and mine stays to be copied. Seen at 9 it is written once, and undone the note says later")
func aNoteTypedOverAnotherOne() throws {
    let b = try CommentedBoard("A")
    let (panel, id) = (try b.picture("A"), MarkID.generate())
    let sheet = try b.onDisk.sheets[0]
    func note(_ words: String) -> Mark {
        let note = Note(
            at: MarkPoint(x: 10, y: 4)!, text: NoteText(words)!, size: MarkLength(20)!, width: MarkLength(160)!,
            color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)
        return Mark(id: id, panel: panel, shape: .note(note))
    }
    /// Another program has the note say `words` at `revision`.
    func write(_ words: String, at revision: UInt64) throws {
        let board = Board(revision: Revision(revision), sheets: [sheet.with(marks: [note(words)])], comments: Comments())
        try BoardFile.encode(board).write(to: URL(filePath: b.file), options: .atomic)
    }
    var status = BoardStatus()
    var editing = BoardEditing()
    func read() throws {
        _ = status.apply(.success(try readSnapshot(b.url.filePath)))
        editing.read(status)
        editing.note?.read(status)
    }
    func perform(_ commit: BoardEditing.Commit) throws -> EditRefusal? {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "nothing to write: \(commit)") }
        let done = EditWrite(edit, on: b.url, in: WindowID()).perform()
        editing.ended(done.edit, done.outcome, in: status)
        if case .failure(let refusal) = done.outcome { return refusal }
        return nil
    }
    try write("old", at: 7)
    try read()
    let opened = editing.editNote(id, in: status)
    let draft = try #require(opened)
    draft.form.setText("mine", for: .note)

    try write("disk", at: 8)
    try read()
    #expect(throws: NoteDraft.Failure.review) { try editing.commit(in: status) }
    #expect(try b.onDisk.revision == Revision(8) && b.onDisk.sheets[0].marks == [note("disk")])
    #expect(draft.accept(try #require(draft.current)))
    try write("later", at: 9)
    #expect(try perform(editing.go(to: .allSheets, in: status)) != nil)
    #expect(draft.form.text(for: .note) == "mine" && editing.note === draft)
    try read()
    #expect(throws: NoteDraft.Failure.review) { try editing.commit(in: status) }
    #expect(try b.onDisk.revision == Revision(9) && b.onDisk.sheets[0].marks == [note("later")])

    #expect(draft.accept(try #require(draft.current)))
    #expect(try perform(editing.commit(in: status)) == nil)
    #expect(try b.onDisk.revision == Revision(10) && b.onDisk.sheets[0].marks == [note("mine")])
    let destination = editing.takeDestination()
    #expect(editing.note == nil && destination == nil)
    try read()
    #expect(try perform(editing.step(.undo, in: status)) == nil)
    #expect(try b.onDisk.revision == Revision(11) && b.onDisk.sheets[0].marks == [note("later")])
}

@Test("Without its only note, the last thing on it, a sheet of no pictures has no room. Undone, the same note is there with the room of 200 by 148 it had, and made again both are gone")
func theLastNoteTakesTheRoomAlong() throws {
    let root = try TemporaryFolder()
    try #require(try tack("new", "b.tack", in: root).status == 0)
    let board = URL(filePath: root.path("b.tack"))
    func onDisk() throws -> Board { try BoardFolder.open(at: board).read() }
    let note = Note(
        at: MarkPoint(x: 0, y: 0)!, text: NoteText("A")!, size: MarkLength(40)!, width: MarkLength(104)!, color: MarkDefaults.noteColor,
        fill: MarkDefaults.noteFill)
    let mark = Mark(id: .generate(), panel: nil, shape: .note(note))
    let sheet = try onDisk().sheets[0].with(marks: [mark], minimumSize: SheetSize(width: 200, height: 148)!)
    try BoardFile.encode(Board(revision: Revision(7), sheets: [sheet], comments: Comments())).write(to: board.appending(path: "board.json"))
    var (status, editing) = (BoardStatus(), BoardEditing())
    func perform(_ commit: BoardEditing.Commit) throws -> SceneSize {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "nothing to write: \(commit)") }
        let done = EditWrite(edit, on: board, in: WindowID()).perform()
        editing.ended(done.edit, done.outcome, in: status)
        _ = status.apply(.success(try readSnapshot(board.filePath)))
        editing.read(status)
        return BoardLayout(try onDisk().sheets[0]).bounds.size
    }
    _ = status.apply(.success(try readSnapshot(board.filePath)))
    editing.read(status)
    let folder = try #require(status.shown?.folderID)
    let empty = SceneSize(width: 0, height: 0), room = SceneSize(width: 200, height: 148)
    let gone = try #require(MarkChange(from: mark, to: nil, on: sheet))
    #expect(try perform(editing.mark(gone, in: folder)) == empty && onDisk().sheets[0].marks.isEmpty)
    #expect(try perform(editing.step(.undo, in: status)) == room && onDisk().sheets[0].marks == [mark])
    #expect(try perform(editing.step(.redo, in: status)) == empty && onDisk().sheets[0].marks.isEmpty)
    #expect(try onDisk().revision == Revision(10))
}

@Test("An arrow made 3 wide by hand is 10 wide again undone, with one that another program put on top of it since left as it is. Made 5 wide by that program it is not made 3 wide again, and both stay")
func anotherProgramsArrowsStay() throws {
    let b = try CommentedBoard("A")
    let picture = try b.picture("A")
    func arrow(_ width: Double, as id: MarkID = .generate()) -> Mark {
        let line = MarkSegment(from: MarkPoint(x: 10, y: 50)!, to: MarkPoint(x: 180, y: 50)!)!
        return Mark(id: id, panel: picture, shape: .arrow(line, Stroke(width: MarkLength(width)!, color: MarkDefaults.strokeColor)))
    }
    let (m, n) = (arrow(10), arrow(10))
    let sheet = try b.onDisk.sheets[0]
    func put(_ marks: [Mark], at revision: UInt64) throws {
        let board = Board(revision: Revision(revision), sheets: [sheet.with(marks: marks)], comments: Comments())
        try BoardFile.encode(board).write(to: URL(filePath: b.file), options: .atomic)
    }
    var (status, editing) = (BoardStatus(), BoardEditing())
    func read() throws {
        _ = status.apply(.success(try readSnapshot(b.url.filePath)))
        editing.read(status)
    }
    /// Makes the edit `commit` gives, and gives what the window says of it.
    func perform(_ commit: BoardEditing.Commit) throws -> String? {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "nothing to write: \(commit)") }
        let done = EditWrite(edit, on: b.url, in: WindowID()).perform()
        editing.ended(done.edit, done.outcome, in: status)
        try read()
        if case .failure(let refusal) = done.outcome { return done.edit.news(of: refusal).message }
        return nil
    }
    try put([m], at: 7)
    try read()
    let shown = try #require(status.shownSheet)
    let narrow = try #require(MarkChange(from: m, to: arrow(3, as: m.id), on: shown))
    #expect(try perform(editing.mark(narrow, in: b.identity)) == nil)
    try put([arrow(3, as: m.id), n], at: 9)
    try read()
    #expect(try perform(editing.step(.undo, in: status)) == nil)
    #expect(try b.onDisk.sheets[0].marks == [m, n])
    try put([arrow(5, as: m.id), n], at: 11)
    try read()
    #expect(try perform(editing.step(.redo, in: status)) == "Can’t redo because the board changed.")
    #expect(try b.onDisk.revision == Revision(11) && b.onDisk.sheets[0].marks == [arrow(5, as: m.id), n])
}
