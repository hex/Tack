import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// A and B in two columns, with Open #5 and two lines on A at [10,20] at revision 7.
private func placedPair() throws -> CommentedBoard {
    let board = try CommentedBoard("AB")
    try board.run("add", "Review.tack", "--new-sheet", "Y", "A.png=C")
    let a = try board.picture("A")
    try board.comment([5: "A"], at: 5)
    let lines = [1, 2].map { y in
        ["op": "create", "type": "line", "on": a.rawValue, "from": [1, y], "to": [9, y]] as [String: Any]
    }
    try JSONSerialization.data(withJSONObject: ["revision": 5, "ops": lines] as [String: Any])
        .write(to: board.folder.url.appending(path: "lines.json"))
    try board.run("mark", "Review.tack", "--sheet", "Sheet 1", "lines.json")
    try #require(try board.edit(at: 6, #"{"op":"place","id":"\#(a)","position":[10,20]}"#).status == 0)
    return board
}

@Test("A before B in AB returns A to the grid once, and Undo after a transfer brings its position back")
func placedInsertAndTransfer() throws -> Void {
    let board = try placedPair()
    let folder = try board.opened
    let seven = try folder.read()
    let (x, y) = (seven.sheets[0], seven.sheets[1])
    let pair = x.rounds[0]
    #expect(seven.revision == Revision(7) && pair.columns.value == 2)
    #expect(pair.panels[0].position?.x == 10 && pair.panels[0].position?.y == 20)
    let (a, b) = (pair.panels[0].id, pair.panels[1].id)
    var selection = BoardSelection()
    selection.read(x, in: try board.identity)
    selection.select(.picture(a))
    let beforeB = try #require(selection.places?.groups.first?.choices.first)
    #expect(beforeB.isOffered)
    selection.selectAll()
    #expect(selection.hasOtherPlaces)
    let insert = LocalMove.pictures([a], round: pair.id, before: b)
    let move = try #require(SheetMove(.within(insert), of: x))
    let eight = try folder.move(move)
    let grid = eight.sheets[0]
    #expect(grid.rounds[0].panels.map(\.id) == [a, b])
    #expect(grid.rounds[0].panels.allSatisfy { $0.position == nil })
    #expect(insert.isIdle(on: grid.rounds))
    selection.read(grid, in: try board.identity)
    #expect(!selection.hasOtherPlaces)
    selection.select(.picture(a))
    #expect(selection.places?.groups.first?.choices.first?.isOffered == false)
    #expect(RoundSizes(pair.panels).size(columns: 2).width == 480)
    let transfer = try #require(SheetMove(.away(.round(pair.id), to: y, name: y.name), of: grid))
    let nine = try folder.move(transfer)
    #expect(nine.sheets[1].rounds.last == grid.rounds[0])
    #expect(nine.sheets[1].marks == x.marks)
    #expect(try board.reviewed.map(\.target.sheet) == [y.id])
    _ = try folder.make(.moving(transfer.change.reversed))
    let restored = try folder.make(.moving(move.change.reversed))
    #expect(restored.sheets == seven.sheets)
    #expect(try board.reviewed.map(\.target.sheet) == [x.id])

    let gather = LocalMove.gather([a], into: .generate(), columns: ColumnCount(1)!, before: nil)
    let gathered = try #require(SheetMove(.within(gather), of: x))
    let own = try folder.move(gathered)
    #expect(own.sheets[0].rounds.last?.panels.first?.position == nil)
    _ = try folder.make(.moving(gathered.change.reversed))
    let away = try #require(SheetMove(.away(.round(pair.id), to: y, name: y.name), of: x))
    let moved = try folder.move(away)
    #expect(moved.sheets[1].rounds.last == grid.rounds[0])
    let back = try folder.make(.moving(away.change.reversed))
    #expect(back.sheets == seven.sheets)
    let more = x.with(rounds: [pair, y.rounds[0]])
    let reordered = try #require(more.making(.round(pair.id, before: nil)))
    #expect(reordered.rounds.last == pair)
    let command = #"{"op":"insert","panels":["\#(a)"],"round":"\#(pair.id)","before":"\#(b)"}"#
    try #require(try board.edit(at: Int(back.revision.value), command).status == 0)
    #expect(try folder.read().sheets[0] == grid)
}

@Test("A changed position refuses the move and repack captured at 7 without changing revision 8")
func placedMoveRace() throws -> Void {
    let board = try placedPair()
    let folder = try board.opened
    let sheets = try folder.read().sheets
    let (x, y) = (sheets[0], sheets[1])
    let pair = x.rounds[0]
    let a = pair.panels[0].id
    let move = try #require(SheetMove(.away(.pictures([a]), to: y, name: y.name), of: x))
    let columns = ColumnsChange(of: pair, on: x.id, to: ColumnCount(1)!)
    try #require(try board.edit(at: 7, #"{"op":"place","id":"\#(a)","position":[30,20]}"#).status == 0)
    let bytes = try board.bytes
    let eight = try folder.read()
    let place = eight.place(of: eight.sheets[0], at: folder.path)
    #expect(throws: TackError.picturesChanged(place: place)) { try folder.move(move) }
    #expect(throws: TackError.orderChanged(place: place)) { try folder.make(.columns(columns)) }
    #expect(try board.bytes == bytes)
    #expect(eight.revision == Revision(8) && eight.panels[0].position?.x == 30)
    let repack = ColumnsChange(of: eight.sheets[0].rounds[0], on: x.id, to: ColumnCount(1)!)
    let nine = try folder.make(.columns(repack))
    #expect(nine.panels[0].position == eight.panels[0].position)
    let op = #"{"op":"move","panels":["\#(a)"],"to":"\#(y.id)"}"#
    try #require(try board.edit(at: 9, op).status == 0)
    #expect(try folder.read().sheets[1].rounds.last?.panels.first?.position == nil)
}
