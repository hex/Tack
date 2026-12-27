import Foundation
@testable import TackCore
import Testing

@Test("A mirror changes the inverse inside the same square. Undo leaves the new mark alone")
func mirrorAndUndo() throws -> Void {
    let board = try transformBoard([8], height: 8)
    let sheet = try board.onDisk.sheets[0]
    let panel = sheet.rounds[0].panels[0]
    let mirror = try #require(PictureChange(on: sheet, lead: panel.id,
                                          transforms: [panel.id: panel.transform.mirroredHorizontally()]))
    let turn = try #require(PictureChange(on: sheet, lead: panel.id,
                                        transforms: [panel.id: panel.transform.turnedRight()]))
    let folder = try board.opened
    let shown = try board.identity
    var actual: PictureChange?
    let eight = try folder.make(mirror, in: shown) { actual = $0 }
    let history = BoardChange.picture(try #require(actual))
    #expect(eight.revision.value == 8 && history.isMade(on: eight))
    #expect(eight.panels[0].transform.flipX)
    #expect(throws: TackError.editConflict(place: eight.place(of: eight.sheets[0], at: folder.path))) {
        try folder.make(turn, in: shown) { _ in Issue.record("A stale turn reached history") }
    }
    let ink = #"{"revision":8,"ops":[{"op":"create","type":"line","on":"\#(panel.id)","from":[0,1],"to":[6,1]}]}"#
    try Data(ink.utf8).write(to: board.folder.url.appending(path: "ink.json"))
    try board.run("mark", "Review.tack", "ink.json")
    let ten = try folder.make(history.reversed, in: shown)
    #expect(ten.revision.value == 10 && history.reversed.isMade(on: ten))
    #expect(ten.sheets[0].marks.count == 1 && ten.panels[0].transform.isIdentity)

    let scale = #"{"op":"transform","id":"\#(panel.id)","scale":2}"#
    try #require(try board.edit(at: 10, scale).status == 0)
    let twelve = try folder.make(history, in: shown)
    #expect(twelve.panels[0].transform.scale == 2 && twelve.panels[0].transform.flipX)
}

@Test("A picture covering the snap target stops the whole move before history sees it")
func coveredSnapTarget() throws -> Void {
    let board = try transformBoard([30, 30, 30], height: 30, revision: 6)
    let ids = try board.onDisk.panels.map(\.id)
    try #require(try board.edit(at: 6, #"{"op":"place","id":"\#(ids[0])","position":[45,0]}"#,
                               #"{"op":"place","id":"\#(ids[1])","position":[100,0]}"#).status == 0)
    let sheet = try board.onDisk.sheets[0]
    let to = try SheetPosition(x: 70, y: 0, image: SheetSize(width: 30, height: 30)!, band: 48)
    let move = try #require(PictureChange(on: sheet, lead: ids[0], positions: [ids[0]: to], snapTargets: [ids[1]]))
    try #require(try board.edit(at: 7, #"{"op":"place","id":"\#(ids[2])","position":[100,0]}"#).status == 0)
    let eight = try board.onDisk
    let folder = try board.opened
    #expect(throws: TackError.editConflict(place: eight.place(of: eight.sheets[0], at: folder.path))) {
        try folder.make(move, in: board.identity) { _ in Issue.record("A covered snap reached history") }
    }
    let unchanged = try board.onDisk
    #expect(unchanged.revision.value == 8 && unchanged.panels[0].position?.x == 45)
}

@Test("Undo and redo move the next round with the first picture and keep both rounds")
func appendedRoundAfterMove() throws -> Void {
    let board = try transformBoard([200], height: 100)
    let sheet = try board.onDisk.sheets[0]
    let panel = sheet.rounds[0].panels[0]
    let down = try SheetPosition(x: 0, y: 400, image: panel.transform.displayed, band: 48)
    let move = try #require(PictureChange(on: sheet, lead: panel.id, positions: [panel.id: down]))
    let folder = try board.opened
    let shown = try board.identity
    var actual: PictureChange?
    let eight = try folder.make(move, in: shown) { actual = $0 }
    #expect(eight.revision.value == 8)
    let history = BoardChange.picture(try #require(actual))
    try board.run("add", "Review.tack", "image0.png=B")
    let ten = try folder.make(history.reversed, in: shown)
    #expect(ten.revision.value == 10 && ten.sheets[0].rounds.count == 2)
    #expect(BoardLayout(ten.sheets[0]).placements[1].labelFrame.minY == 228)
    let eleven = try folder.make(history, in: shown)
    #expect(eleven.revision.value == 11 && eleven.sheets[0].rounds.count == 2)
    #expect(BoardLayout(eleven.sheets[0]).placements[1].labelFrame.minY == 628)
}
