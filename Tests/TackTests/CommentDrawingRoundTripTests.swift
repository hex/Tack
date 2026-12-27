import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

private struct DrawingBoard {
    let board: CommentedBoard
    var status = BoardStatus()
    var editing = BoardEditing()
    let pin = CommentPixel(x: 40, y: 60)

    /// With `isDrawn` comment 5 has a pin and both shapes at revision 7. Without it is as it was at 6, and being typed again.
    init(new: Bool = false, isDrawn: Bool = true) throws {
        board = try CommentedBoard()
        try writeImage(board.folder.path("A.png"), width: 922, height: 2054)
        try board.run("add", "Review.tack", "A.png=A")
        let panel = try board.picture("A")
        if new {
            let sheets = try board.onDisk.sheets
            let comments = try Comments(nextNumber: 5, nextBatch: 3, items: [], batches: [],
                                        targets: CommentTarget.pictures(in: sheets), revision: Revision(6))
            try BoardFile.encode(Board(revision: Revision(6), sheets: sheets, comments: comments)).write(to: URL(filePath: board.file))
        } else {
            try board.comment([5: "A"], at: 6)
        }
        try read()
        if new {
            editing.begin(commentOn: panel, in: status)
            editing.type("Soften this shadow.")
        } else {
            editing.begin(commentNumbered: 5, in: status)
        }
        guard isDrawn else { return }
        editing.place(PinEntry(pin))
        editing.setDrawings([commentArrow, commentBox])
        let commit = editing.commit()
        try write(commit)
    }

    mutating func read() throws {
        _ = status.apply(.success(try readSnapshot(board.url.filePath)))
        editing.read(status)
    }

    mutating func write(_ commit: BoardEditing.Commit) throws {
        guard case .write(let edit) = commit else { Issue.record("Expected a comment write"); return }
        let done = EditWrite(edit, on: board.url, in: WindowID()).perform()
        _ = try done.outcome.get()
        editing.ended(done.edit, done.outcome, in: status)
        try read()
    }
}

@Test("A new pin and two shapes share number 5. Removing only its drawings is reversible without changing its words or pixel")
func drawingOnlyUndo() throws {
    var w = try DrawingBoard(new: true)
    let added = try #require(w.status.board?.openComment(5))
    #expect(added.item.drawings == [commentArrow, commentBox] && added.item.at == w.pin)
    w.editing.begin(commentNumbered: 5, in: w.status)
    #expect(w.editing.comment?.drawings == added.item.drawings)
    w.editing.setDrawings([])
    let changed = w.editing.commit()
    try w.write(changed)
    let cleared = try #require(w.status.board?.openComment(5))
    #expect(cleared.item.drawings.isEmpty && cleared.item.at == w.pin && cleared.item.text == added.item.text)
    try w.write(w.editing.step(.undo, in: w.status))
    #expect(w.status.board?.openComment(5) == added)
    try w.write(w.editing.step(.undo, in: w.status))
    #expect(w.status.board?.comments.items.isEmpty == true)
    try w.write(w.editing.step(.redo, in: w.status))
    #expect(w.status.board?.openComment(5) == added && w.status.board?.comments.nextNumber == 6)
}

@Test("Open 5 at 6 gets its pin and drawings at 7. Undo at 8 and Redo at 9 leave the sheet alone")
func drawingHistory() throws {
    var w = try DrawingBoard()
    let seven = try #require(w.status.board)
    #expect(seven.revision == Revision(7) && seven.sheets[0].marks.isEmpty)
    #expect(seven.openComment(5)?.item.drawings == [commentArrow, commentBox])
    func pixels(_ name: String) throws -> [[UInt8]] {
        try w.board.run("export", "Review.tack", "--width", "256", name)
        return try decoded(fileBytes(w.board.folder.path(name))).pixels
    }
    let withDrawings = try pixels("with.png")
    try w.write(w.editing.step(.undo, in: w.status))
    let withoutDrawings = try pixels("without.png")
    #expect(withDrawings == withoutDrawings)
    let eight = try #require(w.status.board)
    #expect(eight.revision == Revision(8) && eight.openComment(5)?.item.drawings == [] && eight.openComment(5)?.item.at == nil)
    try w.write(w.editing.step(.redo, in: w.status))
    let nine = try #require(w.status.board)
    #expect(nine.revision == Revision(9) && nine.comments == seven.comments && nine.sheets == seven.sheets)
    w.editing.begin(commentNumbered: 5, in: w.status)
    w.editing.place(PinEntry(CommentPixel(x: 922, y: 60)))
    let bytes = try w.board.bytes
    guard case .refused = w.editing.commit() else { Issue.record("Accepted column 922"); return }
    #expect(try w.board.bytes == bytes)
}

@Test("Send seals the edit at 8. Claim at 9 and replay after deletion at 10 keep batch 3 and the 168 by 188 crop")
func drawingDelivery() throws {
    var w = try DrawingBoard()
    let folder = try w.board.opened
    let panel = try w.board.picture("A")
    try w.board.send()
    try w.read()
    #expect(w.status.board?.revision == Revision(8))
    #expect(w.editing.history.next(.undo) == nil && w.editing.history.next(.redo) == nil)
    let directory = try WaitDirectory(at: w.board.folder.url.appending(path: "wait"))
    let claim = try folder.wait(until: .now, in: directory)
    let deleted = try w.board.edit(at: 9, #"{"op":"deletePanel","panels":["\#(panel)"]}"#)
    try #require(deleted.status == 0)
    let replay = try folder.replay(3)
    for (output, fresh) in [(claim, true), (replay, false)] {
        let data = try JSONEncoder().encode(output)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["batch"] as? Int == 3 && json["sentRevision"] as? Int == 8 && json["new"] as? Bool == fresh)
        #expect(json["revision"] as? Int == (fresh ? 9 : 10))
        let items = try #require(json["comments"] as? [[String: Any]])
        let item = try #require(items.first)
        #expect(item["number"] as? Int == 5 && item["at"] as? [Int] == [40, 60])
        #expect(item["crop"] as? [Int] == [0, 0, 168, 188])
        let drawings = try #require(item["drawings"] as? [[String: Any]])
        #expect(drawings.compactMap { $0["type"] as? String } == ["arrow", "rect"])
        #expect(drawings.compactMap { $0["width"] as? Int } == [10, 3])
        #expect(drawings.compactMap { $0["from"] as? [Int] } == [[10, 20], [20, 30]])
        #expect(drawings.compactMap { $0["to"] as? [Int] } == [[40, 60], [80, 90]])
        #expect(drawings.compactMap { $0["color"] as? String } == ["#ff3b30", "#abcdef"])
    }
    let crop = try folder.cropComment(5, to: w.board.folder.url.appending(path: "after.png"))
    #expect(crop.crop == [0, 0, 168, 188])
    #expect(try w.board.onDisk.revision == Revision(10))
}

@Test("An arrow and a box 3 wide typed one after the other on the picture of comment 5 are on the board at 7 with the pin at (40,60), and the sheet is as it was. With 32 on it no more is begun, and the last one can still be changed")
func shapesTypedForAComment() throws {
    var w = try DrawingBoard(isDrawn: false)
    let before = try #require(w.status.board), bytes = try w.board.bytes
    w.editing.place(PinEntry(w.pin))
    /// Has the numbers of the next shape typed, and gives the shapes there are then to the comment.
    func type(_ tool: CommentDrawingDraft.Tool, _ values: [MarkField: String]) throws {
        w.editing.draw(.adding(tool))
        var session = try #require(w.editing.comment.flatMap(CommentDrawingSession.init))
        try session.type()
        for (field, text) in values { session.setText(text, for: field) }
        let isDone = try session.apply()
        #expect(!isDone)
        let isTaken = w.editing.setDrawings(session.ink.drawings)
        #expect(isTaken)
        w.editing.endDrawing()
    }
    try type(.arrow, [.startX: "10", .startY: "20", .endX: "40", .endY: "60"])
    try type(.box, [.startX: "20", .startY: "30", .endX: "80", .endY: "90", .width: "3", .colour: "#abcdef"])
    #expect(try w.board.bytes == bytes)
    let commit = w.editing.commit()
    try w.write(commit)
    let after = try #require(w.status.board)
    #expect(before.revision == Revision(6) && after.revision == Revision(7) && after.sheets == before.sheets)
    #expect(after.openComment(5)?.item.drawings == [commentArrow, commentBox] && after.openComment(5)?.item.at == w.pin)

    w.editing.begin(commentNumbered: 5, in: w.status)
    w.editing.setDrawings(Array(repeating: commentArrow, count: 32))
    w.editing.draw(.adding(.box))
    #expect(!w.editing.isDrawing)
    w.editing.draw(.changing(32))
    #expect(!w.editing.isDrawing)
    w.editing.draw(.changing(31))
    var session = try #require(w.editing.comment.flatMap(CommentDrawingSession.init))
    for (field, text) in [(MarkField.width, "3"), (.endX, "50")] { session.setText(text, for: field) }
    let isDone = try session.apply()
    let wide = CommentDrawing.arrow(
        MarkSegment(from: MarkPoint(x: 10, y: 20)!, to: MarkPoint(x: 50, y: 60)!)!, Stroke(width: MarkLength(3)!, color: MarkColor("#ff3b30")!))
    #expect(isDone && session.ink.drawings.count == 32 && session.ink.drawings.last == wide)
}

@Test("The comment chosen shows its two shapes on its picture, also on another sheet once that is moved there. With the picture gone it shows none, and the card has their ends instead of how many there are. View > Hide Pins has something to hide for as long as they show")
func drawingsOnTheCard() throws {
    var w = try DrawingBoard()
    func list() throws -> CommentList { try CommentList(of: #require(w.status.board)) }
    func row() throws -> CommentList.Row { try #require(list().row(5)) }
    func shown(on sheet: Int) throws -> [CommentDrawing] {
        let layout = try BoardLayout(#require(w.status.board).sheets[sheet])
        let projection = CommentProjection(try row(), in: layout, hidesPins: false, allSheets: false)
        return projection?.marks.compactMap {
            switch $0.shape {
            case .arrow(let line, let stroke): .arrow(line, stroke)
            case .rect(let box, let stroke): .rect(box, stroke)
            default: nil
            }
        } ?? []
    }
    let ends = "Arrow (10, 20) to (40, 60)\nBox (20, 30) to (80, 90)"
    #expect(try shown(on: 0) == [commentArrow, commentBox] && list().hasDrawings)
    #expect(try row().drawn(isWhole: false) == "2 drawings" && row().drawn(isWhole: true) == ends)
    try w.board.send()
    try writeImage(w.board.folder.path("B.png"), width: 20, height: 10)
    try w.board.run("add", "Review.tack", "--new-sheet", "Y", "B.png=B")
    let picture = try w.board.picture("A").rawValue
    let other = try #require(w.board.onDisk.sheets.last).id
    let moved = try w.board.edit(at: 9, #"{"op":"move","panels":["\#(picture)"],"to":"\#(other)"}"#)
    try #require(moved.status == 0, "\(moved.stderr)")
    try w.read()
    #expect(try shown(on: 0).isEmpty && shown(on: 1) == [commentArrow, commentBox] && row().drawn(isWhole: false) == "2 drawings" && list().hasDrawings)
    let deleted = try w.board.edit(at: 10, on: "Y", #"{"op":"deletePanel","panels":["\#(picture)"]}"#)
    try #require(deleted.status == 0, "\(deleted.stderr)")
    try w.read()
    #expect(try shown(on: 0).isEmpty && shown(on: 1).isEmpty && row().drawn(isWhole: false) == ends && !list().hasDrawings)
}
