import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// A one-row board at the requested revision, with one original for each width.
func transformBoard(_ widths: [Int], height: Int, revision: UInt64 = 7) throws -> CommentedBoard {
    let board = try CommentedBoard(of: [])
    var args = ["add", "Review.tack"]
    for (index, width) in widths.enumerated() {
        let name = "image\(index).png"
        try writeImage(board.folder.path(name), width: width, height: height, shade: index)
        args.append(name)
    }
    try board.run(args)
    let initial = Board(revision: Revision(revision), sheets: try board.onDisk.sheets, comments: Comments())
    try BoardFile.encode(initial).write(to: URL(filePath: board.file))
    return board
}

private func panelFields(_ data: Data) throws -> [String: Any] {
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let sheet = (root["sheets"] as? [[String: Any]])?.first ?? root
    let round = try #require((sheet["rounds"] as? [[String: Any]])?.first)
    return try #require((round["panels"] as? [[String: Any]])?.first)
}

@Test("A 6 by 4 original keeps its position and native dimensions through a complete transform and reset")
func transformAndReset() throws -> Void {
    let board = try transformBoard([6], height: 4)
    let id = try board.onDisk.panels[0].id
    let place = #"{"op":"place","id":"\#(id)","position":[10,20]}"#
    let change = #"{"op":"transform","id":"\#(id)","crop":[1,1,4,2],"flipX":true,"quarterTurns":1,"scale":2}"#
    try #require(try board.edit(at: 7, place).status == 0)
    let result = try board.edit(at: 8, change)
    try #require(result.status == 0)
    let receipt = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
    #expect(receipt["results"] as? [[String: [String]]] == [["ids": [id.rawValue]]])
    let nine = try board.onDisk
    #expect(nine.revision.value == 9)
    let list = try tack("list", "Review.tack", in: board.folder)
    for data in [try board.bytes, Data(list.stdout.utf8)] {
        let fields = try panelFields(data)
        #expect(fields["width"] as? Int == 6 && fields["height"] as? Int == 4)
        #expect(fields["crop"] as? [Int] == [1, 1, 4, 2])
        #expect(fields["flipX"] as? Bool == true && fields["flipY"] == nil)
        #expect(fields["quarterTurns"] as? Int == 1 && fields["scale"] as? Int == 2)
        #expect(fields["position"] as? [Int] == [10, 20])
    }
    let layout = BoardLayout(nine.sheets[0])
    #expect(layout.rounds[0].cellPitch == SceneSize(width: 84, height: 136))
    #expect(layout.bounds.size == SceneSize(width: 14, height: 76))
    let placement = layout.placements[0]
    #expect(placement.scaleX == 2 && placement.scaleY == 2)
    #expect(placement.containsNativeEdge(MarkPoint(x: 5, y: 3)!))
    #expect(!placement.containsNativeEdge(MarkPoint(x: 5.5, y: 3)!))
    let placeOnSheet = placement.mapping
    #expect(placeOnSheet.frame == SceneRect(x: 10, y: 68, width: 4, height: 8))
    let centre = MarkPoint(x: 1.5, y: 1.5)!
    #expect(placeOnSheet.scenePoint(for: centre) == ScenePoint(x: 13, y: 75))
    #expect(placeOnSheet.nativePoint(for: ScenePoint(x: 13, y: 75)) == centre)
    #expect(RoundSizes(nine.panels).size(columns: 1) == SceneSize(width: 4, height: 56))
    let reset = #"{"op":"transform","id":"\#(id)"}"#
    try #require(try board.edit(at: 9, reset).status == 0)
    let ten = try board.bytes
    let fields = try panelFields(ten)
    for key in ["crop", "flipX", "flipY", "quarterTurns", "scale"] { #expect(fields[key] == nil) }
    #expect(fields["position"] as? [Int] == [10, 20])
    try #require(try board.edit(at: 10, reset).status == 0)
    #expect(try board.bytes == ten)
}

@Test("A refused transform leaves the place before it unpublished. A smaller picture keeps room for background ink")
func transformRefusalsAndFloor() throws -> Void {
    let board = try transformBoard([200], height: 100)
    let id = try board.onDisk.panels[0].id
    let seven = try board.bytes
    let place = #"{"op":"place","id":"\#(id)","position":[10,20]}"#
    for (field, code) in [
        (#""scale":0"#, "invalid-transform"), (#""crop":[1,1,200,100]"#, "invalid-transform"),
        (#""quarterTurns":4"#, "invalid-transform"), (#""flipX":null"#, "invalid-edit"),
        (#""position":null"#, "invalid-edit"), (#""crop":[0,0,1.5,1]"#, "invalid-edit")
    ] {
        let result = try board.edit(at: 7, place, #"{"op":"transform","id":"\#(id)",\#(field)}"#)
        #expect(result.error?["error"] == code)
        #expect(result.stderr.contains(".ops[1]"))
        #expect(try board.bytes == seven)
    }
    let ink = #"{"revision":7,"ops":[{"op":"create","type":"line","on":"board","from":[0,1],"to":[150,1]}]}"#
    try Data(ink.utf8).write(to: board.folder.url.appending(path: "ink.json"))
    try board.run("mark", "Review.tack", "ink.json")
    try #require(try board.edit(at: 8, #"{"op":"transform","id":"\#(id)","scale":0.5}"#).status == 0)
    let sheet = try board.onDisk.sheets[0]
    #expect(BoardLayout(rounds: sheet.rounds).bounds.size == SceneSize(width: 100, height: 98))
    #expect(sheet.minimumSize == SheetSize(width: 200, height: 148))
}
