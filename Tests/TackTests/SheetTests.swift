import CryptoKit
import Foundation
@testable import TackCore
@testable import TackViewer
import Synchronization
import Testing

/// The id Tack gives the first sheet of a board it makes and the one sheet of a format 2 board.
private let firstSheetID = "s-00000000-0000-4000-8000-000000000000"

private func json(_ text: String) throws -> NSObject {
    try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSObject)
}

private func storedBoard(_ board: String, in folder: TemporaryFolder) throws -> NSDictionary {
    try #require(try json(String(decoding: fileBytes(folder.path("\(board)/board.json")), as: UTF8.self)) as? NSDictionary)
}

/// Stores the image at `source` in the board as Tack names it, and gives the path board.json names it by.
private func storeImage(_ source: String, in board: String, of folder: TemporaryFolder) throws -> String {
    let digest = SHA256.hash(data: try fileBytes(folder.path(source))).map { String(format: "%02x", $0) }.joined()
    let image = "images/\(digest).png"
    try FileManager.default.copyItem(atPath: folder.path(source), toPath: folder.path("\(board)/\(image)"))
    return image
}

@Test("A format 2 board keeps every byte while it is listed, refuses a change and is given a round it has; its first change writes it as format 3, its one sheet named Sheet 1 with every id, mark and place in order")
func formatTwoBoardBecomesOneSheet() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    let image = try storeImage("a.png", in: "b.tack", of: folder)
    let rounds = """
        [{"id": "r-00000000-0000-4000-8000-000000000002", "columns": 1, "panels": [
           {"id": "p-00000000-0000-4000-8000-000000000002", "label": "Top", "image": "\(image)", "width": 200, "height": 100}]},
         {"id": "r-00000000-0000-4000-8000-000000000001", "columns": 3, "panels": [
           {"id": "p-00000000-0000-4000-8000-000000000001", "label": null, "image": "\(image)", "width": 200, "height": 100}]}]
        """
    let marks = """
        [{"id": "m-00000000-0000-4000-8000-000000000009", "type": "line", "on": "p-00000000-0000-4000-8000-000000000001",
          "from": [1.5, 2], "to": [10, 20], "width": 10, "color": "#ff3b30"},
         {"id": "m-00000000-0000-4000-8000-000000000003", "type": "note", "at": [5, 8], "text": "Hi", "size": 40, "width": 128,
          "color": "#1a1a1a", "fill": "#ffe27a"}]
        """
    let boardFile = folder.path("b.tack/board.json")
    let formatTwo = Data(#"{"revision": 7, "format": 2, "marks": \#(marks), "rounds": \#(rounds)}"#.utf8)
    try formatTwo.write(to: URL(filePath: boardFile))

    let listed = try #require(try json(tack("list", "b.tack", in: folder).stdout) as? NSDictionary)
    #expect(listed["revision"] as? Int == 7)
    #expect((listed["rounds"] as? [NSDictionary])?.map { $0["id"] as? String } == [
        "r-00000000-0000-4000-8000-000000000002", "r-00000000-0000-4000-8000-000000000001",
    ])
    #expect(try listed["marks"] as? NSObject == json(marks))
    try Data(#"{"revision": 6, "ops": [{"op": "delete", "id": "m-00000000-0000-4000-8000-000000000009"}]}"#.utf8)
        .write(to: folder.url.appending(path: "stale.json"))
    #expect(try tack("mark", "b.tack", "stale.json", in: folder).error?["error"] == "revision-conflict")
    #expect(try tack("add", "b.tack", "gone.png", in: folder).error?["error"] == "image-not-found")
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let root = Darwin.open(board.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    try #require(root >= 0)
    defer { close(root) }
    let again = try board.addRound(
        [ImportRequest(source: folder.url.appending(path: "a.png"), label: nil)], columns: ColumnCount(1)!,
        id: RoundID(rawValue: "r-00000000-0000-4000-8000-000000000001")!, to: .sheet(.only), in: root, recording: nil)
    #expect(again.board.revision == Revision(7))
    #expect(try fileBytes(boardFile) == formatTwo)

    let added = try tack("add", "b.tack", "a.png=New", in: folder).output(AddOutput.self)
    let new: NSDictionary = [
        "id": added.round, "columns": 1,
        "panels": [["id": added.panels[0].id, "label": "New", "image": image, "width": 200, "height": 100]],
    ]
    let kept = try #require(try json(rounds) as? [NSDictionary])
    #expect(try storedBoard("b.tack", in: folder) == [
        "format": 3, "revision": 8,
        "sheets": [["id": firstSheetID, "name": "Sheet 1", "rounds": kept + [new], "marks": try json(marks)]],
    ] as NSDictionary)
}

@Test("A sheet with ink of its own stays as long as it was on a side its pictures leave, also when they take more of it again, and keeps nothing on a side where they took more. A least size with a side below 0, or one past the whole numbers a Double holds, is refused, and so is any in format 2")
func inkKeepsTheRoomPicturesLeave() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    try Data(#"{"revision": 1, "ops": [{"op": "create", "on": "board", "type": "line", "from": [1, 1], "to": [190, 140]}]}"#.utf8)
        .write(to: folder.url.appending(path: "line.json"))
    for arguments in [["new", "b.tack"], ["add", "b.tack", "a.png"], ["mark", "b.tack", "line.json"]] {
        try #require(try tack(arguments, in: folder).status == 0)
    }
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let root = Darwin.open(board.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    try #require(root >= 0)
    defer { close(root) }
    /// Puts a picture of this size, under its label band of 48 px, in the place of the sheet's one, and gives the least
    /// size written.
    func write(_ width: Int, _ height: Int) throws -> [Int]? {
        _ = try board.rewriteBoard(in: root) { current throws(TackError) in
            let sheet = current.sheets[0], picture = sheet.rounds[0].panels[0]
            let panel = Panel(id: picture.id, label: nil, image: picture.image, size: PixelSize(width: width, height: height)!)
            return current.putting(sheet.with(rounds: [Round(id: sheet.rounds[0].id, columns: ColumnCount(1)!, panels: [panel])!]))
        }
        return try StoredBoard(board.boardFile).sheet["minimumSize"] as? [Int]
    }
    #expect(try StoredBoard(board.boardFile).sheet["minimumSize"] == nil)
    #expect(try write(80, 252) == [200, 0])
    #expect(try tack("list", "b.tack", in: folder).output(ListOutput.self).bounds == .init(x: 0, y: 0, width: 200, height: 300))
    #expect(try write(250, 252) == [200, 0])

    func problem(format: Int, _ size: String) -> TackError? {
        let sheet = #""rounds": [], "marks": [], "minimumSize": \#(size)"#
        let json = format == 2
            ? #"{"format": 2, "revision": 1, \#(sheet)}"#
            : #"{"format": 3, "revision": 1, "sheets": [{"id": "\#(firstSheetID)", "name": "A", \#(sheet)}]}"#
        do throws(TackError) {
            _ = try BoardFile.parse(Data(json.utf8), file: "b")
            return nil
        } catch {
            return error
        }
    }
    let sides = "expected a whole number from 0 to 9007199254740991, found"
    #expect(problem(format: 3, "[200, -1]") == .malformedBoard(file: "b", at: ".sheets[0].minimumSize[1]", problem: "\(sides) -1"))
    #expect(problem(format: 3, "[9007199254740992, 1]")
        == .malformedBoard(file: "b", at: ".sheets[0].minimumSize[0]", problem: "\(sides) 9007199254740992"))
    #expect(problem(format: 2, "[0, 0]") == .malformedBoard(file: "b", at: ".minimumSize", problem: "unknown key"))
}

@Test("A round given fewer columns leaves the sheet the width a line on the sheet itself lies in, and no more height than its pictures take")
func repackKeepsTheRoomOfInk() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    try Data(#"{"revision": 1, "ops": [{"op": "create", "on": "board", "type": "line", "from": [1000, 80], "to": [1010, 90]}]}"#.utf8)
        .write(to: folder.url.appending(path: "line.json"))
    for arguments in [["new", "b.tack"], ["add", "b.tack", "-c", "4", "a.png", "a.png", "a.png", "a.png"], ["mark", "b.tack", "line.json"]] {
        try #require(try tack(arguments, in: folder).status == 0)
    }
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    #expect(try StoredBoard(board.boardFile).sheet["minimumSize"] == nil)
    let round = try board.read().rounds[0]
    let repacked = try board.make(.columns(ColumnsChange(of: round, on: .initial, to: ColumnCount(2)!)))
    #expect(BoardLayout(rounds: repacked.rounds).bounds.size == SceneSize(width: 480, height: 376))
    #expect(try StoredBoard(board.boardFile).sheet["minimumSize"] as? [Int] == [1040, 0])
    #expect(try tack("list", "b.tack", in: folder).output(ListOutput.self).bounds == .init(x: 0, y: 0, width: 1040, height: 376))
}

@Test("A round has a label in format 3 alone: a format 2 board with one is refused at its path, and one without keeps every byte when a label is given that it has already. The first label given to a round writes it as format 3, with that label and everything else as it was, and the round can have none again")
func roundsHaveLabelsInFormatThree() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    let image = try storeImage("a.png", in: "b.tack", of: folder)
    let boardFile = folder.path("b.tack/board.json")
    func round(_ label: String = "") -> String {
        """
        {"id": "r-00000000-0000-4000-8000-000000000001", \(label)"columns": 2, "panels": [
           {"id": "p-00000000-0000-4000-8000-000000000001", "label": null, "image": "\(image)", "width": 200, "height": 100}]}
        """
    }
    func formatTwo(_ round: String) -> Data { Data(#"{"revision": 7, "format": 2, "marks": [], "rounds": [\#(round)]}"#.utf8) }

    try formatTwo(round(#""label": "Red", "#)).write(to: URL(filePath: boardFile))
    #expect(try tack("list", "b.tack", in: folder).error == [
        "error": "malformed-board", "message": "\(boardFile) at .rounds[0].label: unknown key",
    ])

    let original = formatTwo(round())
    try original.write(to: URL(filePath: boardFile))
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let object = BoardObject.round(try #require(RoundID(rawValue: "r-00000000-0000-4000-8000-000000000001")))
    let red = try #require(BoardLabel(" Red  "))
    #expect(try board.relabel(LabelChange(object, on: .initial, from: nil, to: nil)).revision == Revision(7))
    #expect(try fileBytes(boardFile) == original)

    #expect(try board.relabel(LabelChange(object, on: .initial, from: nil, to: red)).revision == Revision(8))
    let labelled = try json(round(#""label": " Red  ", "#))
    #expect(try storedBoard("b.tack", in: folder) == [
        "format": 3, "revision": 8, "sheets": [["id": firstSheetID, "name": "Sheet 1", "rounds": [labelled], "marks": []]],
    ] as NSDictionary)
    let listed = try #require(try json(tack("list", "b.tack", in: folder).stdout) as? NSDictionary)
    #expect((listed["rounds"] as? [NSDictionary])?.map { $0["label"] as? String } == [" Red  "])

    let written = try fileBytes(boardFile)
    let oneLine = "expected a non-empty string with no line break or control character, found "
    for (label, problem) in [
        ("null", "expected a string, found null"), (#""""#, oneLine + #""""#), (#""a\u2028b""#, oneLine + "\"a\u{2028}b\""),
    ] {
        let text = try #require(String(bytes: written, encoding: .utf8)).replacing("\" Red  \"", with: label)
        try Data(text.utf8).write(to: URL(filePath: boardFile))
        #expect(try tack("list", "b.tack", in: folder).error == [
            "error": "malformed-board", "message": "\(boardFile) at .sheets[0].rounds[0].label: \(problem)",
        ])
    }
    try Data(written).write(to: URL(filePath: boardFile))

    #expect(try board.relabel(LabelChange(object, on: .initial, from: red, to: nil)).revision == Revision(9))
    #expect(try storedBoard("b.tack", in: folder) == [
        "format": 3, "revision": 9, "sheets": [["id": firstSheetID, "name": "Sheet 1", "rounds": [try json(round())], "marks": []]],
    ] as NSDictionary)
}

@Test("A label typed anew with other code points is written, though it reads the same, and one left as it is, byte for byte, is not. Undone from another sheet and made again it has its own bytes each time, and the round it is in keeps its label")
func labelsAreKeptByteForByte() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    let image = try storeImage("a.png", in: "b.tack", of: folder)
    let panel = "p-00000000-0000-4000-8000-000000000001"
    let boardFile = folder.path("b.tack/board.json"), board = URL(filePath: folder.path("b.tack"))
    try Data(#"""
        {"revision": 7, "format": 3, "sheets": [
          {"id": "\#(firstSheetID)", "name": "Sheet 1", "marks": [], "rounds": [
            {"id": "r-00000000-0000-4000-8000-000000000001", "label": "Red", "columns": 1, "panels": [
              {"id": "\#(panel)", "label": "\u00e9", "image": "\#(image)", "width": 200, "height": 100}]}]},
          {"id": "\#(secondSheetID)", "name": "Step 2", "marks": [], "rounds": []}]}
        """#.utf8).write(to: URL(filePath: boardFile))
    let (composed, decomposed): ([UInt8], [UInt8]) = ([0xc3, 0xa9], [0x65, 0xcc, 0x81])
    /// The revision, the bytes of the picture's label and the round's label on disk.
    func onDisk() throws -> (revision: Int?, label: [UInt8]?, round: String?) {
        let stored = try storedBoard("b.tack", in: folder)
        let round = try #require(((stored["sheets"] as? [NSDictionary])?[0]["rounds"] as? [NSDictionary])?[0])
        let label = (round["panels"] as? [NSDictionary])?[0]["label"] as? String
        return (stored["revision"] as? Int, label.map { Array($0.utf8) }, round["label"] as? String)
    }
    let object = BoardObject.picture(try #require(PanelID(rawValue: panel)))

    var status = BoardStatus()
    var editing = BoardEditing()
    /// Makes the edit `commit` gives, and has the window take what came of it and read the board.
    func make(_ commit: BoardEditing.Commit) throws {
        guard case .write(let edit) = commit else {
            Issue.record("nothing to write: \(commit)")
            return
        }
        editing.ended(edit, edit.perform(on: board), in: status)
        _ = status.apply(.success(try readSnapshot(board.filePath)))
        editing.read(status)
    }
    func typing(_ text: String?) -> BoardEditing.Commit {
        editing.begin(object, in: status)
        if let text { editing.type(text) }
        return editing.commit()
    }
    _ = status.apply(.success(try readSnapshot(board.filePath)))
    try make(typing("e\u{301}"))
    #expect(try onDisk() == (8, decomposed, "Red"))

    let written = try fileBytes(boardFile)
    #expect(typing(nil) == .nothing)
    #expect(typing("e\u{301}") == .nothing)
    #expect(try fileBytes(boardFile) == written)

    _ = status.select(try #require(SheetID(rawValue: secondSheetID)), leaving: nil)
    try make(editing.step(.undo, in: status))
    #expect(try onDisk() == (9, composed, "Red"))
    #expect(editing.step(.undo, in: status) == .nothing)
    try make(editing.step(.redo, in: status))
    #expect(try onDisk() == (10, decomposed, "Red"))
}

private let secondSheetID = "s-00000000-0000-4000-8000-000000000002"

/// Writes a second sheet, Step 2, into the board.json at `path`, with `rounds` on it and no marks, and
/// raises the revision by 1, as a change made beside the test's would.
private func writeSecondSheet(into path: String, rounds: [NSDictionary] = []) throws {
    let board = try #require(try json(String(decoding: fileBytes(path), as: UTF8.self)) as? NSDictionary)
    let sheets = try #require(board["sheets"] as? [NSDictionary])
    try JSONSerialization.data(withJSONObject: [
        "format": 3, "revision": try #require(board["revision"] as? Int) + 1,
        "sheets": sheets + [["id": secondSheetID, "name": "Step 2", "rounds": rounds, "marks": []]],
    ] as NSDictionary).write(to: URL(filePath: path))
}

private func roundOfOne(_ image: String, width: Int, height: Int) -> NSDictionary {
    [
        "id": "r-00000000-0000-4000-8000-000000000002", "columns": 1,
        "panels": [["id": "p-00000000-0000-4000-8000-000000000002", "label": "B", "image": image, "width": width, "height": height]],
    ]
}

@Test("Save As copies the images of every sheet, and the copy holds the same sheets")
func copyHoldsEverySheet() throws {
    let fixture = try DraftFixture()
    let folder = fixture.folder
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 20, height: 10, shade: 1)
    try writeImage(folder.path("b.png"), width: 30, height: 10, shade: 2)
    try #require(try tack("add", "b.tack", "a.png=A", in: folder).status == 0)
    let second = try storeImage("b.png", in: "b.tack", of: folder)
    try writeSecondSheet(into: folder.path("b.tack/board.json"), rounds: [roundOfOne(second, width: 30, height: 10)])

    let copied = try fixture.store.copyBoard(at: folder.url.appending(path: "b.tack"), to: folder.url.appending(path: "copy.tack"))
    #expect(copied.revision == Revision(2))
    #expect(try storedBoard("copy.tack", in: folder) == storedBoard("b.tack", in: folder))
    #expect(try listing(folder.path("copy.tack/images")).count == 2)
    #expect(try fileBytes(folder.path("copy.tack/\(second)")) == fileBytes(folder.path("b.png")))
}

@Test("A drop on a temporary board's second sheet lands there, is known to have committed, and is added once when it is dropped again")
func dropOnTheSecondSheetCommits() throws {
    let fixture = try DraftFixture()
    let (draft, _) = try fixture.store.createDraft([try fixture.image("a.png", shade: 1)])
    try writeSecondSheet(into: draft.boardURL.appending(path: "board.json").filePath)
    let round = RoundID.generate()
    let second = SheetTarget.id(try #require(SheetID(rawValue: secondSheetID)))
    let drop = [try fixture.image("b.png", shade: 2)]

    let added = try draft.appendRound(drop, as: round, to: second)
    #expect(added.board.revision == Revision(3))
    #expect(added.board.sheets.map { $0.rounds.map(\.id).contains(round) } == [false, true])
    #expect(try draft.lastDrop() == .committed(round))
    let again = try draft.appendRound(drop, as: round, to: second)
    #expect(again.round == added.round)
    #expect(again.board == added.board)
}

@Test("A window shows its board's first sheet: a round that lands on another one leaves the empty first sheet as it is on screen, and the first round of the first sheet is laid out and fitted")
func windowShowsTheFirstSheet() throws {
    let folder = try TemporaryFolder()
    let board = folder.path("b.tack")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    let image = try storeImage("a.png", in: "b.tack", of: folder)
    var status = BoardStatus()
    var overlay = TestOverlay()
    #expect(show([.success(try readSnapshot(board))], status: &status, overlay: &overlay).map(layOutFits) == [false])

    try writeSecondSheet(into: folder.path("b.tack/board.json"), rounds: [roundOfOne(image, width: 200, height: 100)])
    #expect(show([.success(try readSnapshot(board))], status: &status, overlay: &overlay).map(layOutFits) == [])
    #expect(status.board?.revision == Revision(1))

    _ = try BoardFolder.open(at: URL(filePath: board)).addRound(
        [ImportRequest(source: folder.url.appending(path: "a.png"), label: "A")], columns: ColumnCount(1)!, to: .sheet(.id(.initial)))
    #expect(show([.success(try readSnapshot(board))], status: &status, overlay: &overlay).map(layOutFits) == [true])
}

/// Runs tack with `arguments` in `folder`, which must succeed, and gives the JSON it prints.
private func printed(_ arguments: String..., in folder: TemporaryFolder) throws -> NSDictionary {
    let result = try tack(arguments, in: folder)
    try #require(result.status == 0, "\(arguments): \(result.stderr)")
    return try #require(try json(result.stdout) as? NSDictionary)
}

/// Writes `ops` against `revision` to batch.json in `folder`.
private func writeBatch(_ revision: Int, _ ops: [[String: Any]], in folder: TemporaryFolder) throws {
    try JSONSerialization.data(withJSONObject: ["revision": revision, "ops": ops]).write(to: folder.url.appending(path: "batch.json"))
}

@Test("add --new-sheet makes the sheet and its first round in one change, list tells the sheets apart and lists the one chosen, and new --sheet names the first")
func newSheetTakesTheRound() throws {
    let folder = try TemporaryFolder()
    let board = folder.path("b.tack")
    #expect(try printed("new", "b.tack", in: folder) == ["board": board, "revision": 0])
    try writeImage(folder.path("a.png"), width: 200, height: 100)

    let added = try printed("add", "b.tack", "--new-sheet", "Step 2", "a.png=A", in: folder)
    let sheet = try #require(added["sheet"] as? NSDictionary)
    let step = try #require(sheet["id"] as? String)
    #expect(step != firstSheetID)
    #expect(Set(added.allKeys as? [String] ?? []) == ["board", "panels", "revision", "round", "sheet"])
    #expect(sheet == ["id": step, "name": "Step 2"])
    #expect(try printed("list", "b.tack", in: folder) == [
        "board": board, "revision": 1,
        "sheets": [
            ["id": firstSheetID, "name": "Sheet 1", "roundCount": 0, "panelCount": 0, "markCount": 0],
            ["id": step, "name": "Step 2", "roundCount": 1, "panelCount": 1, "markCount": 0],
        ],
    ])
    let listed = try printed("list", "b.tack", "--sheet", "Step 2", in: folder)
    #expect(Set(listed.allKeys as? [String] ?? []) == ["board", "bounds", "marks", "revision", "rounds", "sheet"])
    #expect(listed["sheet"] as? NSDictionary == sheet)
    #expect(listed["bounds"] as? NSDictionary == ["x": 0, "y": 0, "width": 200, "height": 148])
    #expect((listed["rounds"] as? [NSDictionary])?.map { $0["id"] as? String } == [added["round"] as? String])
    #expect(try printed("list", "b.tack", "--sheet-id", firstSheetID, in: folder) == [
        "board": board, "revision": 1, "sheet": ["id": firstSheetID, "name": "Sheet 1"],
        "bounds": ["x": 0, "y": 0, "width": 0, "height": 0], "rounds": [], "marks": [],
    ])

    #expect(try printed("new", "c.tack", "--sheet", "Day 1", in: folder) == ["board": folder.path("c.tack"), "revision": 0])
    #expect(try printed("list", "c.tack", in: folder)["sheet"] as? NSDictionary == ["id": firstSheetID, "name": "Day 1"])
}

@Test("A command reaches only the sheet it names: its labels, panels, mark ids, space and rounds, and refuses another sheet's by name")
func commandsStayOnTheirSheet() throws {
    let folder = try TemporaryFolder()
    let board = folder.path("b.tack")
    let boardFile = folder.path("b.tack/board.json")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("large.png"), width: 400, height: 300, shade: 1)
    try writeImage(folder.path("small.png"), width: 200, height: 100, shade: 2)
    let first = try tack("add", "b.tack", "large.png=A", in: folder).output(AddOutput.self).panels[0].id
    let second = try tack("add", "b.tack", "--new-sheet", "Step 2", "small.png=A", in: folder).output(AddOutput.self).panels[0].id
    let step: NSDictionary = try #require(try printed("list", "b.tack", "--sheet", "Step 2", in: folder)["sheet"] as? NSDictionary)

    // Both sheets have a panel labelled A.
    func line(_ id: String, on target: Any, to end: [Int] = [20, 20]) -> [String: Any] {
        ["op": "create", "id": id, "type": "line", "on": target, "from": [1, 1], "to": end]
    }
    try writeBatch(2, [line(markM, on: ["label": "A"])], in: folder)
    #expect(try printed("mark", "b.tack", "--sheet", "Sheet 1", "batch.json", in: folder) == [
        "board": board, "revision": 3, "ids": [markM], "sheet": ["id": firstSheetID, "name": "Sheet 1"],
    ])
    try writeBatch(3, [line(markN, on: ["label": "A"])], in: folder)
    #expect(try printed("mark", "b.tack", "batch.json", "--sheet-id", try #require(step["id"] as? String), in: folder) == [
        "board": board, "revision": 4, "ids": [markN], "sheet": step,
    ])
    func marks(_ sheet: String) throws -> [[String?]] {
        let listed = try #require(try printed("list", "b.tack", "--sheet", sheet, in: folder)["marks"] as? [NSDictionary])
        return listed.map { [$0["id"] as? String, $0["on"] as? String] }
    }
    #expect(try marks("Sheet 1") == [[markM, first]])
    #expect(try marks("Step 2") == [[markN, second]])

    let before = try fileBytes(boardFile)
    let batch = folder.path("batch.json")
    let listStep = "tack list '\(board)' --sheet 'Step 2'"
    let unused = "m-00000000-0000-4000-8000-0000000000a3"
    for (op, code, problem) in [
        (line(unused, on: first), "panel-not-found",
         ".ops[0].on: no panel \(first). Set \"on\" to a panel id string from \(listStep)."),
        (line(unused, on: "board", to: [300, 200]), "mark-out-of-bounds",
         ".ops[0].to: point [300,200] outside board x=[0,200] y=[0,148]. Use a point inside both ranges."),
        (line(markM, on: "board"), "mark-exists",
         ".ops[0].id: mark \(markM) is already in use on the sheet \"Sheet 1\" of \(board). Use an unused id for this create and all later references to the new mark."),
        (["op": "delete", "id": markM], "mark-not-found",
         ".ops[0].id: no mark \(markM). Copy only the intended mark's id from \(listStep) or, if that mark is absent, drop this op and send no batch if no ops remain."),
    ] as [([String: Any], String, String)] {
        try writeBatch(4, [op], in: folder)
        #expect(try tack("mark", "b.tack", "--sheet", "Step 2", "batch.json", in: folder)
            == CommandResult(status: 1, stdout: "", stderr: errorLine(code, "\(batch) at \(problem)")))
    }
    #expect(try tack("export", "b.tack", "--sheet", "Step 2", "--panel", first, "out.png", in: folder) == CommandResult(
        status: 1, stdout: "", stderr: errorLine("panel-not-found", "no panel \(first) on the sheet \"Step 2\" of the board at \(board)")))
    #expect(try fileBytes(boardFile) == before)

    #expect(try printed("export", "b.tack", "--sheet", "Step 2", "--width", "200", "out.png", in: folder) == [
        "board": board, "revision": 4, "sheet": step, "output": folder.path("out.png"), "width": 200, "height": 148,
    ])
    #expect(try printed("add", "b.tack", "--sheet", "Sheet 1", "small.png", in: folder)["sheet"] as? NSDictionary
        == ["id": firstSheetID, "name": "Sheet 1"])
    let sheets = try #require(try printed("list", "b.tack", in: folder)["sheets"] as? [NSDictionary])
    #expect(sheets.map { [$0["roundCount"] as? Int, $0["panelCount"] as? Int, $0["markCount"] as? Int] } == [[2, 2, 1], [1, 1, 1]])
}

@Test("On a board with several sheets add, mark and export without a sheet, or with one that is not there or cannot be, are refused, name the fix and write nothing")
func severalSheetsNeedAChoice() throws {
    let folder = try TemporaryFolder()
    let board = folder.path("b.tack")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 200, height: 100, shade: 1)
    try writeImage(folder.path("b.png"), width: 200, height: 100, shade: 2)
    try #require(try tack("add", "b.tack", "a.png=A", in: folder).status == 0)
    try #require(try tack("add", "b.tack", "--new-sheet", "Step 2", "a.png=A", in: folder).status == 0)
    try writeBatch(2, [["op": "create", "type": "line", "on": ["label": "A"], "from": [1, 1], "to": [20, 20]]], in: folder)
    let before = try fileBytes(folder.path("b.tack/board.json"))
    let images = try listing(folder.path("b.tack/images"))

    let required = "the board at \(board) has 2 sheets and none was chosen. Run tack list '\(board)' to see them and choose one with --sheet or --sheet-id."
    let missing = "no sheet named \"step 2\" on the board at \(board). Copy a name from tack list '\(board)' or make the sheet with tack add --new-sheet."
    let missingID = "no sheet s-00000000-0000-4000-8000-000000000009 on the board at \(board). Copy a sheet's id from tack list '\(board)'."
    let duplicate = "the board at \(board) has a sheet named \"Step 2\" already. Choose another name, or add to that sheet with --sheet."
    let invalid = "a sheet's name must not be blank, start or end with whitespace, or hold a line break or control character, got \"Step 3 \". Use a name such as 'Step 2'."
    let add = ["add", "b.tack", "b.png"], mark = ["mark", "b.tack", "batch.json"]
    let export = ["export", "b.tack", "--width", "200", "out.png"], list = ["list", "b.tack"]
    var refusals = [add, mark, export].map { ($0, "sheet-required", required) }
    for command in [add, mark, export, list] {
        refusals.append((command + ["--sheet", "step 2"], "sheet-not-found", missing))
        refusals.append((command + ["--sheet-id", "s-00000000-0000-4000-8000-000000000009"], "sheet-not-found", missingID))
        refusals.append((command + ["--sheet", "Step 3 "], "invalid-sheet-name", invalid))
    }
    refusals.append((add + ["--new-sheet", "Step 2"], "duplicate-sheet", duplicate))
    refusals.append((add + ["--new-sheet", "Step 3 "], "invalid-sheet-name", invalid))
    refusals.append((["new", "c.tack", "--sheet", "Step 3 "], "invalid-sheet-name", invalid))
    for (arguments, code, message) in refusals {
        #expect(try tack(arguments, in: folder) == CommandResult(status: 1, stdout: "", stderr: errorLine(code, message)), "\(arguments)")
    }
    #expect(try fileBytes(folder.path("b.tack/board.json")) == before)
    #expect(try listing(folder.path("b.tack/images")) == images)
    #expect(try listing(folder.path("")).filter { !$0.hasPrefix(".") }.sorted() == ["a.png", "b.png", "b.tack", "batch.json"])
}

@Test("An add whose image is refused makes no sheet and leaves no image")
func refusedImportMakesNoSheet() throws {
    let folder = try TemporaryFolder()
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    try Data("not an image".utf8).write(to: folder.url.appending(path: "notes.png"))
    let before = try fileBytes(folder.path("b.tack/board.json"))
    #expect(try tack("add", "b.tack", "--new-sheet", "Step 2", "a.png", "notes.png", in: folder)
        == CommandResult(status: 1, stdout: "", stderr: errorLine("not-an-image", "\(folder.path("notes.png")) is not an image")))
    #expect(try fileBytes(folder.path("b.tack/board.json")) == before)
    #expect(try listing(folder.path("b.tack/images")) == [])

    // Another file has the name of the second image, which the add meets once it has stored the first.
    try writeImage(folder.path("b.png"), width: 200, height: 100, shade: 1)
    let taken = try storeImage("b.png", in: "b.tack", of: folder)
    try fileBytes(folder.path("a.png")).write(to: folder.url.appending(path: "b.tack/\(taken)"))
    #expect(try tack("add", "b.tack", "--new-sheet", "Step 2", "a.png", "b.png", in: folder)
        == CommandResult(status: 1, stdout: "", stderr: errorLine("io", "store \(folder.path("b.tack/\(taken)")): File exists")))
    #expect(try fileBytes(folder.path("b.tack/board.json")) == before)
    #expect(try listing(folder.path("b.tack/images")).map { "images/\($0)" } == [taken])
}

/// Both adds have checked the board and stored their image before either can write.
@Test("Of two adds that make a sheet of one name at once, one lands, and the other is refused with duplicate-sheet and leaves no image")
func oneOfTwoEqualNewSheetsLands() throws {
    let folder = try TemporaryFolder()
    let board = folder.path("b.tack")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    let holder = LockHolder(try BoardFolder.open(at: URL(filePath: board)))
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let running = try ["a.png", "b.png"].enumerated().map { index, name in
        try writeImage(folder.path(name), width: 20, height: 10, shade: index + 1)
        return try startTack(["add", "b.tack", "--new-sheet", "Step 2", name], in: folder)
    }
    try waitForStoredImages(2, in: folder.path("b.tack/images"))
    holder.release.signal()
    #expect(holder.finished.wait(timeout: .now() + 60) == .success)
    let results = try running.map { try $0.finish() }

    let landed = try #require(results.first { $0.status == 0 }).output(AddOutput.self)
    #expect(results.filter { $0.status != 0 } == [CommandResult(status: 1, stdout: "", stderr: errorLine(
        "duplicate-sheet", "the board at \(board) has a sheet named \"Step 2\" already. Choose another name, or add to that sheet with --sheet."))])
    let sheets = try BoardFolder.open(at: URL(filePath: board)).read().sheets
    #expect(sheets.map(\.name.rawValue) == ["Sheet 1", "Step 2"])
    #expect(sheets.map(\.rounds.count) == [0, 1])
    #expect(try listing(folder.path("b.tack/images")).map { folder.path("b.tack/images/\($0)") } == landed.panels.map(\.image))
}

/// The refused add stored the image first, so the one that lands found it there and waits behind it.
@Test("An add that chose no sheet is refused when a second sheet appears while it waits, and takes back its image without taking it from an add of the same image that lands after it")
func refusedAddLeavesASharedImage() throws {
    let folder = try TemporaryFolder()
    let board = folder.path("b.tack")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 20, height: 10)
    let holder = LockHolder(try BoardFolder.open(at: URL(filePath: board)))
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let refused = try startTack(["add", "b.tack", "a.png"], in: folder)
    try waitForStoredImages(1, in: folder.path("b.tack/images"))
    let lands = try startTack(["add", "b.tack", "--sheet", "Sheet 1", "a.png"], in: folder)
    // Time for it to find the image stored and wait on the lock.
    usleep(1_000_000)
    try writeSecondSheet(into: folder.path("b.tack/board.json"))
    holder.release.signal()
    #expect(holder.finished.wait(timeout: .now() + 60) == .success)

    #expect(try refused.finish() == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "sheet-required",
        "the board at \(board) has 2 sheets and none was chosen. Run tack list '\(board)' to see them and choose one with --sheet or --sheet-id.")))
    let landed = try lands.finish().output(AddOutput.self)
    #expect(landed.revision == 2)
    #expect(try fileBytes(landed.panels[0].image) == fileBytes(folder.path("a.png")))
    #expect(try listing(folder.path("b.tack/images")).count == 1)
}

@Test("An add to a sheet chosen by name lands on that sheet when, while it waits, the sheet is renamed and another takes its name")
func addStaysWithTheSheetItChose() throws {
    let folder = try TemporaryFolder()
    let boardFile = folder.path("b.tack/board.json")
    try #require(try tack("new", "b.tack", "--sheet", "Work", in: folder).status == 0)
    try writeSecondSheet(into: boardFile)
    try writeImage(folder.path("a.png"), width: 20, height: 10)
    let holder = LockHolder(try BoardFolder.open(at: folder.url.appending(path: "b.tack")))
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let running = try startTack(["add", "b.tack", "--sheet", "Work", "a.png"], in: folder)
    try waitForStoredImages(1, in: folder.path("b.tack/images"))
    let sheets = try #require(try storedBoard("b.tack", in: folder)["sheets"] as? [NSDictionary])
    try JSONSerialization.data(withJSONObject: [
        "format": 3, "revision": 2,
        "sheets": zip(sheets, ["Old", "Work"]).map { sheet, name in
            ["id": sheet["id"]!, "name": name, "rounds": sheet["rounds"]!, "marks": sheet["marks"]!]
        },
    ] as NSDictionary).write(to: URL(filePath: boardFile))
    holder.release.signal()
    #expect(holder.finished.wait(timeout: .now() + 60) == .success)

    let result = try running.finish()
    #expect(result.stderr == "")
    let receipt = try #require(try json(result.stdout) as? NSDictionary)
    #expect(receipt["sheet"] as? NSDictionary == ["id": firstSheetID, "name": "Old"])
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack")).read()
    #expect(board.sheets.map(\.name.rawValue) == ["Old", "Work"])
    #expect(board.sheets.map(\.rounds.count) == [1, 0])
}

@Test("Images added for a window go only to the folder and the sheet it shows: with a copy of the board put in its place, before the add or while it waits for the board, neither of the two gets a round or keeps an image, and a round that is on the board is not taken for the one added")
func addForAWindowStaysInItsFolder() throws {
    let folder = try TemporaryFolder()
    let (path, aside, copy) = (folder.path("b.tack"), folder.path("aside.tack"), folder.path("copy.tack"))
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    var stored = try StoredBoard("\(path)/board.json")
    stored.revision = 6
    try stored.json().write(to: URL(filePath: "\(path)/board.json"))
    try writeSecondSheet(into: "\(path)/board.json")
    try FileManager.default.copyItem(atPath: path, toPath: copy)
    let before = try fileBytes("\(path)/board.json")
    let images = try [("a.png", 1), ("b.png", 2)].map { name, shade in
        try writeImage(folder.path(name), width: 20, height: 10, shade: shade)
        return ImportRequest(source: folder.url.appending(path: name), label: nil)
    }
    let (first, second) = (SheetID.initial, try #require(SheetID(rawValue: secondSheetID)))
    let board = try BoardFolder.open(at: URL(filePath: path))
    let shown = try readSnapshot(path).folderID
    @Sendable func add(_ id: RoundID = .generate(), to sheet: SheetID) -> Result<SheetPieces, RoundNotPut> {
        Result { () throws(RoundNotPut) in
            let put = try board.addRound(images, as: id, to: sheet, in: shown)
            #expect(put.failure == nil && put.thumbnailFailures.isEmpty)
            return put.pieces
        }
    }
    func swap(_ place: String, for other: String) throws {
        try #require(rename(path, place) == 0 && rename(other, path) == 0)
    }

    // Its images are stored, and it waits for the board.
    let holder = LockHolder(board)
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let outcome = Mutex<Result<SheetPieces, RoundNotPut>?>(nil)
    let ended = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        let added = add(to: second)
        outcome.withLock { $0 = added }
        ended.signal()
    }
    try waitForStoredImages(2, in: "\(path)/images")
    try swap(aside, for: copy)
    holder.release.signal()
    #expect(ended.wait(timeout: .now() + 60) == .success)
    #expect(outcome.withLock { $0 } == .failure(.refused(.boardNotFound(path: path))))
    #expect(add(to: second) == .failure(.refused(.boardNotFound(path: path))))
    for board in [path, aside] {
        #expect(try fileBytes("\(board)/board.json") == before && listing("\(board)/images").isEmpty, "\(board)")
    }

    // The folder the window shows is back.
    try swap(copy, for: aside)
    let id = RoundID.generate()
    let put = try add(id, to: second).get()
    let after = try board.read()
    #expect(after.revision == Revision(8) && after.sheets.map(\.rounds.count) == [0, 1])
    let round = try #require(after.sheets[1].rounds.first)
    #expect(round.id == id && round.columns.value == 2 && round.panels.map(\.label) == [nil, nil])
    #expect(try round.panels.map { try fileBytes("\(path)/\($0.image.path)") } == ["a.png", "b.png"].map { try fileBytes(folder.path($0)) })
    #expect(put == SheetPieces(round: id, on: after))
    #expect(add(id, to: first) == .failure(.refused(.picturesChanged(place: after.place(of: after.sheets[0], at: path)))))
    #expect(try board.read() == after)
}

/// The add stored the image itself, or found it stored and kept a copy of its own.
@Test("An add whose image is taken out of images/ while it waits for the lock is refused, and board.json names no missing image", arguments: [false, true])
func addRefusesAnImageGoneBeforeItWrites(storedBefore: Bool) throws {
    let folder = try TemporaryFolder()
    let images = folder.path("b.tack/images")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 20, height: 10)
    let image = try storeImage("a.png", in: "b.tack", of: folder)
    if !storedBefore { try FileManager.default.removeItem(atPath: folder.path("b.tack/\(image)")) }
    let before = try fileBytes(folder.path("b.tack/board.json"))
    let holder = LockHolder(try BoardFolder.open(at: folder.url.appending(path: "b.tack")))
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let running = try startTack(["add", "b.tack", "a.png"], in: folder)
    // The image under its own name, and the add's copy beside it when the image was there before.
    let deadline = ContinuousClock.now + .seconds(60)
    while case let names = try listing(images), !(names.contains(URL(filePath: image).lastPathComponent) && names.count == (storedBefore ? 2 : 1)) {
        try #require(ContinuousClock.now < deadline, "the add stored \(names)")
        usleep(10_000)
    }
    // Time for the add to go from storing its image to waiting on the lock.
    usleep(300_000)
    for name in try listing(images) { try FileManager.default.removeItem(atPath: "\(images)/\(name)") }
    holder.release.signal()
    #expect(holder.finished.wait(timeout: .now() + 60) == .success)

    #expect(try running.finish() == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "io", "store \(folder.path("b.tack/\(image)")): No such file or directory")))
    #expect(try fileBytes(folder.path("b.tack/board.json")) == before)
}

@Test("A sheet made without a name goes after the others as the lowest Sheet N no sheet has, also when several are made at once, each in a change of its own; a name in use makes none")
func madeSheetsTakeTheNextFreeName() throws {
    let folder = try TemporaryFolder()
    let path = folder.path("b.tack")
    let boardFile = folder.path("b.tack/board.json")
    try #require(try tack("new", "b.tack", "--sheet", "Sheet 2", in: folder).status == 0)
    let board = try BoardFolder.open(at: URL(filePath: path))
    #expect(try board.createSheet().sheet.name.rawValue == "Sheet 1")
    let notes = try board.createSheet(named: SheetName("Notes"))
    #expect(notes.board.revision == Revision(2))
    #expect(notes.board.sheets.map(\.name.rawValue) == ["Sheet 2", "Sheet 1", "Notes"])
    #expect(notes.sheet == notes.board.sheets[2] && notes.sheet.rounds.isEmpty && notes.sheet.marks.isEmpty)

    // Each has checked the board before any can write.
    let holder = LockHolder(board)
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let made = Mutex<[Result<String, TackError>]>([])
    let done = DispatchGroup()
    for _ in 0..<6 {
        done.enter()
        Thread.detachNewThread {
            let result = Result { () throws(TackError) in try board.createSheet().sheet.name.rawValue }
            made.withLock { $0.append(result) }
            done.leave()
        }
    }
    usleep(300_000)
    holder.release.signal()
    #expect(done.wait(timeout: .now() + 60) == .success)
    #expect(made.withLock { $0.map { try? $0.get() } }.map { $0 ?? "refused" }.sorted()
        == ["Sheet 3", "Sheet 4", "Sheet 5", "Sheet 6", "Sheet 7", "Sheet 8"])
    let after = try board.read()
    #expect(after.revision == Revision(8))
    #expect(after.sheets.dropFirst(3).map(\.name.rawValue) == ["Sheet 3", "Sheet 4", "Sheet 5", "Sheet 6", "Sheet 7", "Sheet 8"])

    let before = try fileBytes(boardFile)
    #expect(throws: TackError.duplicateSheet(try #require(SheetName("Notes")), board: path)) { try board.createSheet(named: SheetName("Notes")) }
    #expect(try fileBytes(boardFile) == before)
}

@Test("A rename lands when an agent wrote to another sheet meanwhile and changes the name alone; one whose sheet was renamed while it waited, whose sheet is gone or whose name is another sheet's is refused, and one to the name the sheet has writes nothing")
func renameKeepsWhatItDidNotSee() throws {
    let folder = try TemporaryFolder()
    let path = folder.path("b.tack")
    let boardFile = folder.path("b.tack/board.json")
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try #require(try tack("add", "b.tack", "--new-sheet", "Step 2", "a.png=A", in: folder).status == 0)
    let board = try BoardFolder.open(at: URL(filePath: path))
    let second = try board.read().sheets[1].id
    func name(_ text: String) throws -> SheetName { try #require(SheetName(text)) }

    try #require(try tack("add", "b.tack", "--sheet", "Sheet 1", "a.png=B", in: folder).status == 0)
    let stored = try storedBoard("b.tack", in: folder)
    let renamed = try board.renameSheet(second, from: name("Step 2"), to: name("Plan"))
    #expect(renamed.board.revision == Revision(3) && renamed.sheet.id == second)
    let sheets = try #require(stored["sheets"] as? [NSDictionary])
    let plan = try #require(sheets[1].mutableCopy() as? NSMutableDictionary)
    plan["name"] = "Plan"
    #expect(try storedBoard("b.tack", in: folder) == ["format": 3, "revision": 3, "sheets": [sheets[0], plan]] as NSDictionary)

    // The rename has checked the board, and waits, when another one writes the sheet's name.
    let holder = LockHolder(board)
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let refused = Mutex<TackError?>(nil)
    let done = DispatchSemaphore(value: 0)
    let (from, to) = (try name("Plan"), try name("Mine"))
    Thread.detachNewThread {
        do throws(TackError) {
            _ = try board.renameSheet(second, from: from, to: to)
        } catch {
            refused.withLock { $0 = error }
        }
        done.signal()
    }
    usleep(300_000)
    plan["name"] = "Theirs"
    let theirs = try JSONSerialization.data(withJSONObject: ["format": 3, "revision": 4, "sheets": [sheets[0], plan]] as NSDictionary)
    try theirs.write(to: URL(filePath: boardFile))
    holder.release.signal()
    #expect(done.wait(timeout: .now() + 60) == .success)
    let stale = TackError.sheetRenamed(from: from, found: try name("Theirs"), board: path)
    #expect(refused.withLock { $0 } == stale)
    #expect(stale.code == "sheet-renamed")
    #expect(stale.message
        == "the sheet \"Plan\" of the board at \(path) was renamed \"Theirs\" meanwhile and keeps that name. Rename it again from \"Theirs\".")

    let gone = try #require(SheetID(rawValue: "s-00000000-0000-4000-8000-000000000009"))
    for (id, to, error) in [
        (second, "Sheet 1", .duplicateSheet(try name("Sheet 1"), board: path)), (gone, "Mine", .sheetIDNotFound(gone, board: path)),
    ] as [(SheetID, String, TackError)] {
        #expect(throws: error) { try board.renameSheet(id, from: name("Theirs"), to: name(to)) }
    }
    let same = try board.renameSheet(second, from: name("Theirs"), to: name("Theirs"))
    #expect(same.board.revision == Revision(4) && same.sheet.id == second)
    #expect(try fileBytes(boardFile) == theirs)
}

@Test("A board at its last revision refuses a new sheet and a rename, and is left as it is")
func lastRevisionTakesNoSheet() throws {
    let folder = try TemporaryFolder()
    let path = folder.path("b.tack")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    var stored = try StoredBoard(folder.path("b.tack/board.json"))
    stored.revision = Int(Int64.max)
    let last = try stored.json()
    try last.write(to: URL(filePath: folder.path("b.tack/board.json")))
    let board = try BoardFolder.open(at: URL(filePath: path))
    #expect(throws: TackError.revisionExhausted(board: path)) { try board.createSheet() }
    #expect(throws: TackError.revisionExhausted(board: path)) { try board.renameSheet(.initial, from: .initial, to: #require(SheetName("Notes"))) }
    #expect(try fileBytes(folder.path("b.tack/board.json")) == last)
}

@Test("mark still reads a batch file named --sheet or --, and a sheet named --help is reached by its id")
func optionLikeNamesStayReachable() throws {
    let folder = try TemporaryFolder()
    let board = folder.path("b.tack")
    try #require(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 200, height: 100)
    try #require(try tack("add", "b.tack", "a.png=A", in: folder).status == 0)
    let line: [String: Any] = ["op": "create", "type": "line", "on": "board", "from": [1, 1], "to": [20, 20]]
    for (revision, name, arguments) in [
        (1, "--sheet", ["--sheet"]), (2, "--", ["--"]), (3, "--sheet", ["--sheet", "Sheet 1", "--", "--sheet"]),
    ] {
        try writeBatch(revision, [line], in: folder)
        let file = folder.path(name)
        if FileManager.default.fileExists(atPath: file) { try FileManager.default.removeItem(atPath: file) }
        try FileManager.default.moveItem(atPath: folder.path("batch.json"), toPath: file)
        let result = try tack(["mark", "b.tack"] + arguments, in: folder)
        #expect(result.status == 0, "\(arguments): \(result.stderr)")
    }

    // A command line cannot make a sheet of this name, as --help anywhere asks for help.
    var stored = try StoredBoard(folder.path("b.tack/board.json"))
    stored.sheet["name"] = "--help"
    stored.sheet["marks"] = []
    try stored.json().write(to: URL(filePath: folder.path("b.tack/board.json")))
    #expect(try printed("list", "b.tack", "--sheet-id", firstSheetID, in: folder)["sheet"] as? NSDictionary
        == ["id": firstSheetID, "name": "--help"])
    try #require(try tack("add", "b.tack", "--new-sheet", "Step 2", "a.png=A", in: folder).status == 0)
    try writeBatch(1, [line], in: folder)
    #expect(try tack("mark", "b.tack", "--sheet-id", firstSheetID, "batch.json", in: folder)
        == CommandResult(status: 1, stdout: "", stderr: errorLine(
            "revision-conflict",
            "\(folder.path("batch.json")) at .revision: expected 1, board has revision 5. Run tack list '\(board)' --sheet-id \(firstSheetID) and rebuild the batch.")))
}

/// The id of prefix `prefix` that ends in the number `number`, in twelve digits.
private func numbered(_ prefix: String, _ number: Int) -> String {
    "\(prefix)-00000000-0000-4000-8000-" + String(format: "%012d", number)
}

/// Review.tack with the sheets X and Y, for `tack edit`: every round, picture and mark on it has a number, which its id ends in.
/// Its pictures are all 200x100.
private struct NumberedBoard {
    let folder: TemporaryFolder
    private let image: ImageRef

    init() throws {
        folder = try TemporaryFolder()
        try #require(try tack("new", "Review.tack", in: folder).status == 0)
        try writeImage(folder.path("a.png"), width: 200, height: 100)
        image = try #require(ImageRef(path: try storeImage("a.png", in: "Review.tack", of: folder)))
    }

    var path: String { folder.path("Review.tack") }
    var bytes: Data { get throws { try fileBytes("\(path)/board.json") } }
    var onDisk: Board { get throws { try BoardFolder.open(at: URL(filePath: path)).read() } }

    func picture(_ number: Int, _ label: String? = nil) -> Panel {
        Panel(id: PanelID(rawValue: numbered("p", number))!, label: label, image: image, size: PixelSize(width: 200, height: 100)!)
    }

    /// A round of `columns` columns, or without them in one row.
    func round(_ number: Int, _ pictures: [Panel], label: String? = nil, columns: Int? = nil) -> Round {
        Round(
            id: RoundID(rawValue: numbered("r", number))!, label: label.flatMap(BoardLabel.init),
            columns: ColumnCount(columns ?? pictures.count)!, panels: pictures)!
    }

    /// A line from (10, 80) to (20, 90) of the picture of that number, or of the sheet itself.
    func line(_ number: Int, on picture: Int? = nil) -> Mark {
        let segment = MarkSegment(from: MarkPoint(x: 10, y: 80)!, to: MarkPoint(x: 20, y: 90)!)!
        return Mark(
            id: MarkID(rawValue: numbered("m", number))!, panel: picture.map { PanelID(rawValue: numbered("p", $0))! },
            shape: .line(segment, Stroke(width: MarkLength(10)!, color: MarkColor("#ff3b30")!)))
    }

    /// The board's two sheets, X with at least `room`.
    func sheets(x: [Round], marks: [Mark] = [], room: SheetSize = .zero, y: [Round] = [], marksOfY: [Mark] = []) -> [BoardSheet] {
        [
            BoardSheet(id: .initial, name: SheetName("X")!, rounds: x, marks: marks, minimumSize: room),
            BoardSheet(id: SheetID(rawValue: numbered("s", 1))!, name: SheetName("Y")!, rounds: y, marks: marksOfY),
        ]
    }

    /// Puts `sheets` on the board, at `revision`.
    func write(_ sheets: [BoardSheet], at revision: Revision = Revision(7)) throws {
        try BoardFile.encode(Board(revision: revision, sheets: sheets)).write(to: URL(filePath: "\(path)/board.json"))
    }

    /// Writes `batch` to `name` and starts `tack edit` on X with that as its standard input.
    func start(_ batch: String, from name: String = "batch.json") throws -> RunningCommand {
        try Data(batch.utf8).write(to: folder.url.appending(path: name))
        return try startTack(["edit", "Review.tack", "--sheet", "X", "-"], in: folder, stdin: folder.path(name))
    }

    func edit(_ batch: String) throws -> CommandResult { try start(batch).finish() }

    /// What an edit prints that leaves the board at `revision`, given what it says of each operation.
    func receipt(_ results: [[String: Any]], at revision: Int) -> NSDictionary {
        ["board": path, "revision": revision, "sheet": ["id": firstSheetID, "name": "X"], "results": results]
    }
}

@Test("Each operation of tack edit changes what it names on the sheet chosen and nothing else, in one revision, and the receipt names that")
func editsChangeWhatTheyName() throws {
    let board = try NumberedBoard()
    let (one, two, three) = (board.picture(1), board.picture(2), board.picture(3))
    let (first, second) = (board.round(1, [one, two]), board.round(2, [three]))
    let runs = [
        (
            #"{"op":"label","id":"p-00000000-0000-4000-8000-000000000001","label":"Proof"}"#, [numbered("p", 1)],
            board.sheets(x: [board.round(1, [board.picture(1, "Proof"), two]), second])
        ),
        (
            #"{"op":"insert","panels":["p-00000000-0000-4000-8000-000000000001"],"round":"r-00000000-0000-4000-8000-000000000002","before":"p-00000000-0000-4000-8000-000000000003"}"#,
            [numbered("p", 1)], board.sheets(x: [board.round(1, [two], columns: 2), board.round(2, [one, three], columns: 1)])
        ),
        (
            #"{"op":"orderRound","round":"r-00000000-0000-4000-8000-000000000002","before":"r-00000000-0000-4000-8000-000000000001"}"#,
            [numbered("r", 2)], board.sheets(x: [second, first])
        ),
        (
            #"{"op":"move","round":"r-00000000-0000-4000-8000-000000000001","to":"s-00000000-0000-4000-8000-000000000001"}"#,
            [numbered("r", 1)], board.sheets(x: [second], y: [first])
        ),
        (
            #"{"op":"deletePanel","panels":["p-00000000-0000-4000-8000-000000000002"]}"#,
            [numbered("p", 2)], board.sheets(x: [board.round(1, [one], columns: 2), second])
        ),
        (
            #"{"op":"deleteRound","round":"r-00000000-0000-4000-8000-000000000002"}"#,
            [numbered("r", 2)], board.sheets(x: [first])
        ),
    ]
    for (operation, ids, after) in runs {
        try board.write(board.sheets(x: [first, second]))
        let result = try board.edit(#"{"revision":7,"ops":[\#(operation)]}"#)
        #expect(result.status == 0 && result.stderr == "", "\(operation): \(result.stderr)")
        #expect(try json(result.stdout) == board.receipt([["ids": ids]], at: 8), "\(operation)")
        #expect(try board.onDisk == Board(revision: Revision(8), sheets: after), "\(operation)")
    }
}

/// What the first operation of `editsChangeWhatTheyName` does, for the batches that go wrong.
private let proofOperation = #"{"op":"label","id":"p-00000000-0000-4000-8000-000000000001","label":"Proof"}"#

@Test("A batch of tack edit that has its revision twice is refused, though both are the board's, and changes nothing")
func editRefusesARepeatedKey() throws {
    let board = try NumberedBoard()
    try board.write(board.sheets(x: [board.round(1, [board.picture(1), board.picture(2)]), board.round(2, [board.picture(3)])]))
    let before = try board.bytes
    #expect(try board.edit(#"{"revision":7,"revision":7,"ops":[\#(proofOperation)]}"#) == CommandResult(
        status: 1, stdout: "", stderr: errorLine(
            "invalid-edit",
            #"stdin at .: repeated key "revision". Keep one value for "revision" if this key is allowed here, or remove every occurrence of it."#)))
    #expect(try board.bytes == before)
}

@Test("Of two edits made against one revision at once, both waiting for the board, one lands and the other is refused with revision-conflict")
func oneOfTwoEqualEditsLands() throws {
    let board = try NumberedBoard()
    try board.write(board.sheets(x: [board.round(1, [board.picture(1, "A"), board.picture(2, "B")])]))
    let holder = LockHolder(try BoardFolder.open(at: URL(filePath: board.path)))
    try #require(holder.acquired.wait(timeout: .now() + 10) == .success)
    let labels = ["Left", "Right"]
    let running = try labels.map { label in
        try board.start(#"{"revision":7,"ops":[{"op":"label","id":"\#(numbered("p", 2))","label":"\#(label)"}]}"#, from: "\(label).json")
    }
    // Time for both to read the board and wait on the lock.
    usleep(1_000_000)
    holder.release.signal()
    #expect(holder.finished.wait(timeout: .now() + 60) == .success)
    let results = try running.map { try $0.finish() }

    let landed = try #require(results.firstIndex { $0.status == 0 })
    #expect(try json(results[landed].stdout) == board.receipt([["ids": [numbered("p", 2)]]], at: 8))
    #expect(results[1 - landed] == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "revision-conflict",
        "stdin at .revision: expected 7, board has revision 8. Run tack list '\(board.path)' --sheet 'X' and rebuild the batch.")))
    #expect(try board.onDisk == Board(revision: Revision(8), sheets: board.sheets(
        x: [board.round(1, [board.picture(1, "A"), board.picture(2, labels[landed])])])))
}

@Test("Edits that leave a sheet as it was write nothing, raise no revision and still tell what they named, also at the last revision. A label written with other code points is a change, though it reads the same, and that revision refuses it")
func editsThatChangeNothingWriteNothing() throws {
    let board = try NumberedBoard()
    try board.write(board.sheets(x: [board.round(1, [board.picture(1, "\u{e9}"), board.picture(2, "B")])]), at: .last)
    let before = try board.bytes
    func batch(_ number: Int, _ labels: [String]) -> String {
        let operations = labels.map { #"{"op":"label","id":"\#(numbered("p", number))","label":"\#($0)"}"# }
        return #"{"revision":9223372036854775807,"ops":[\#(operations.joined(separator: ","))]}"#
    }
    let result = try board.edit(batch(2, ["A", "B"]))
    #expect(result.status == 0 && result.stderr == "", "\(result.stderr)")
    let ids = ["ids": [numbered("p", 2)]]
    #expect(try json(result.stdout) == board.receipt([ids, ids], at: Int.max))
    #expect(try board.edit(batch(1, [#"e\u0301"#])) == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "revision-exhausted",
        "\(board.path) is at the last revision, 9223372036854775807, and takes no more changes. Create a separate board with tack new <board.tack>.")))
    #expect(try board.bytes == before)
}

@Test("An edit refused at one of its operations takes back those before it: a picture inserted before itself is refused, and the label it was given just before is not written")
func refusedEditTakesNothing() throws {
    let board = try NumberedBoard()
    try board.write(board.sheets(x: [board.round(1, [board.picture(1, "A"), board.picture(2, "B")])]))
    let before = try board.bytes
    let b = numbered("p", 2)
    #expect(try board.edit(
        #"{"revision":7,"ops":[{"op":"label","id":"\#(b)","label":"A"},{"op":"insert","panels":["\#(b)"],"round":"\#(numbered("r", 1))","before":"\#(b)"}]}"#
    ) == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "invalid-gap",
        "stdin at .ops[1].before: no stationary panel \(b) at this step in the receiving round. Use a panel that stays in that round or null for the end.")))
    #expect(try board.bytes == before)
}

@Test("A picture inserted in another round and back leaves the board as it was, with no room kept under a line on the sheet for the size it had in between")
func editsBackToTheStartKeepNoRoom() throws {
    let board = try NumberedBoard()
    try board.write(board.sheets(
        x: [board.round(1, [board.picture(1), board.picture(2)]), board.round(2, [board.picture(3), board.picture(4)])], marks: [board.line(1)]))
    let before = try board.bytes
    let b = numbered("p", 2)
    let result = try board.edit(#"""
        {"revision":7,"ops":[{"op":"insert","panels":["\#(b)"],"round":"\#(numbered("r", 2))","before":"\#(numbered("p", 3))"},
          {"op":"insert","panels":["\#(b)"],"round":"\#(numbered("r", 1))","before":null}]}
        """#)
    #expect(result.status == 0 && result.stderr == "", "\(result.stderr)")
    #expect(try json(result.stdout) == board.receipt([["ids": [b]], ["ids": [b]]], at: 7))
    #expect(try board.bytes == before && board.onDisk.sheets[0].minimumSize == .zero)
    #expect(try tack("list", "Review.tack", "--sheet", "X", in: board.folder).output(ListOutput.self).bounds
        == .init(x: 0, y: 0, width: 480, height: 376))
}

@Test("A round that an operation leaves without pictures is gone for the operations after it: ordering it is refused, and its picture stays where it was")
func editRefusesARoundThatWent() throws {
    let board = try NumberedBoard()
    try board.write(board.sheets(x: [board.round(1, [board.picture(1), board.picture(2)]), board.round(2, [board.picture(3)])]))
    let before = try board.bytes
    let (first, second) = (numbered("r", 1), numbered("r", 2))
    #expect(try board.edit(#"""
        {"revision":7,"ops":[{"op":"insert","panels":["\#(numbered("p", 3))"],"round":"\#(first)","before":"\#(numbered("p", 1))"},
          {"op":"orderRound","round":"\#(second)","before":"\#(first)"}]}
        """#) == CommandResult(status: 1, stdout: "", stderr: errorLine(
        "round-not-found",
        "stdin at .ops[1].round: no round \(second). Use an id from tack list '\(board.path)' --sheet 'X' that is still present at this step, or drop this op.")))
    #expect(try board.bytes == before)
}

@Test("A picture deleted after it was put in another round is taken from there, with the marks on it, and all else stays: the round it left, the other pictures, the marks on them and on the sheet, and the image file")
func editDeletesAPictureWhereItIsByThen() throws {
    let board = try NumberedBoard()
    try board.write(board.sheets(
        x: [board.round(1, [board.picture(1), board.picture(2)]), board.round(2, [board.picture(3)])],
        marks: [board.line(1, on: 1), board.line(2), board.line(3, on: 3)]))
    let images = try listing("\(board.path)/images")
    let one = numbered("p", 1)
    let result = try board.edit(#"""
        {"revision":7,"ops":[{"op":"insert","panels":["\#(one)"],"round":"\#(numbered("r", 2))","before":"\#(numbered("p", 3))"},
          {"op":"deletePanel","panels":["\#(one)"]}]}
        """#)
    #expect(result.status == 0 && result.stderr == "", "\(result.stderr)")
    #expect(try json(result.stdout) == board.receipt([["ids": [one]], ["ids": [one]]], at: 8))
    // The mark on the sheet keeps the width it had with two pictures side by side.
    #expect(try board.onDisk == Board(revision: Revision(8), sheets: board.sheets(
        x: [board.round(1, [board.picture(2)], columns: 2), board.round(2, [board.picture(3)])],
        marks: [board.line(2), board.line(3, on: 3)], room: SheetSize(width: 480, height: 0)!)))
    #expect(try listing("\(board.path)/images") == images)
}

@Test("Pictures moved to another sheet with tack edit get a round of their own there, which the receipt names: with a column for each and no label, also when they are all a round with a label had. The window's move makes the same of them")
func editMovesPicturesToAnotherSheet() throws {
    let board = try NumberedBoard()
    let (one, two, three) = (board.picture(1), board.picture(2), board.picture(3))
    let last = board.round(2, [three])
    for (moved, label, left) in [([one], nil, [board.round(1, [two], columns: 2), last]), ([one, two], "Pair", [last])] {
        let before = board.sheets(x: [board.round(1, [one, two], label: label), last])
        try board.write(before)
        let ids = moved.map(\.id.rawValue)
        let result = try board.edit(
            #"{"revision":7,"ops":[{"op":"move","panels":["\#(ids.joined(separator: #"",""#))"],"to":"\#(numbered("s", 1))"}]}"#)
        #expect(result.status == 0 && result.stderr == "", "\(result.stderr)")
        let after = try board.onDisk
        let made = try #require(after.sheets[1].rounds.first?.id)
        #expect(try json(result.stdout) == board.receipt([["ids": ids, "newRound": made.rawValue]], at: 8))
        #expect(made != last.id && made != RoundID(rawValue: numbered("r", 1)))
        #expect(after == Board(revision: Revision(8), sheets: board.sheets(
            x: left, y: [Round(id: made, columns: ColumnCount(ids.count)!, panels: moved)!])))

        try board.write(before)
        let move = try #require(SheetMove(.away(.pictures(Set(moved.map(\.id))), to: before[1], name: before[1].name), of: before[0]))
        let byHand = try BoardFolder.open(at: URL(filePath: board.path)).move(move)
        #expect(byHand.sheets[0] == after.sheets[0])
        #expect(byHand.sheets[1].rounds.map(\.panels) == after.sheets[1].rounds.map(\.panels))
        #expect(byHand.sheets[1].rounds.map(\.columns) == after.sheets[1].rounds.map(\.columns))
        #expect(byHand.sheets[1].rounds.map(\.label) == after.sheets[1].rounds.map(\.label))
    }
}

@Test("Pictures and then the round they left, moved to another sheet in one edit, stand there in the order they came, below what was there, with the marks on them above the marks there and in the order those had. Only the pictures get another round, and the window's moves make the same of them")
func editMovesTwiceToOneSheet() throws {
    let board = try NumberedBoard()
    let (a, b, c, d) = (board.picture(1, "A"), board.picture(2, "B"), board.picture(3, "C"), board.picture(4, "D"))
    let before = board.sheets(
        x: [board.round(1, [a, b, c], label: "Letters")], marks: [board.line(3, on: 3), board.line(2, on: 2), board.line(1, on: 1)],
        y: [board.round(2, [d])], marksOfY: [board.line(4, on: 4)])
    try board.write(before)
    let (pair, letters) = ([numbered("p", 1), numbered("p", 3)], numbered("r", 1))
    let result = try board.edit(#"""
        {"revision":7,"ops":[{"op":"move","panels":["\#(pair[0])","\#(pair[1])"],"to":"\#(numbered("s", 1))"},
          {"op":"move","round":"\#(letters)","to":"\#(numbered("s", 1))"}]}
        """#)
    #expect(result.status == 0 && result.stderr == "", "\(result.stderr)")
    let after = try board.onDisk
    try #require(after.sheets[1].rounds.count == 3)
    let made = after.sheets[1].rounds[1].id
    #expect(try json(result.stdout) == board.receipt([["ids": pair, "newRound": made.rawValue], ["ids": [letters]]], at: 8))
    #expect(after == Board(revision: Revision(8), sheets: board.sheets(
        x: [],
        y: [board.round(2, [d]), Round(id: made, columns: ColumnCount(2)!, panels: [a, c])!, board.round(1, [b], label: "Letters", columns: 3)],
        marksOfY: [board.line(4, on: 4), board.line(3, on: 3), board.line(1, on: 1), board.line(2, on: 2)])))

    try board.write(before)
    let byHand = try BoardFolder.open(at: URL(filePath: board.path))
    var seen = before
    for movers in [Movers.pictures([a.id, c.id]), .round(RoundID(rawValue: letters)!)] {
        seen = try byHand.move(#require(SheetMove(.away(movers, to: seen[1], name: seen[1].name), of: seen[0]))).sheets
    }
    #expect(seen[0] == after.sheets[0] && seen[1].marks == after.sheets[1].marks)
    #expect(seen[1].rounds.map(\.panels) == after.sheets[1].rounds.map(\.panels))
    #expect(seen[1].rounds.map(\.columns) == after.sheets[1].rounds.map(\.columns))
    #expect(seen[1].rounds.map(\.label) == after.sheets[1].rounds.map(\.label))
}
