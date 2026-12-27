import Foundation
@testable import TackCore
import Testing

private func positionedBoard(_ fields: String, format: Int = 3, second: Bool = false, wide: Bool = false) -> Data {
    func round(_ n: Int, _ extra: String) -> String {
        let neighbour = wide && n == 1 ? """
        ,{"id":"p-00000000-0000-4000-8000-000000000003","width":720,"height":10,
          "image":"images/\(String(repeating: "b", count: 64)).png"}
        """ : ""
        return """
        {"id":"r-00000000-0000-4000-8000-00000000000\(n)","columns":1,"panels":[
          {"id":"p-00000000-0000-4000-8000-00000000000\(n)","label":"X","width":200,"height":100,
           "image":"images/\(String(repeating: "a", count: 64)).png"\(extra)}\(neighbour)]}
        """
    }
    let rounds = round(1, fields) + (second ? "," + round(2, "") : "")
    let contents = #""rounds":[\#(rounds)],"marks":[]"#
    let sheet = #""sheets":[{"id":"s-00000000-0000-4000-8000-000000000001","name":"X",\#(contents)}]"#
    return Data(#"{"format":\#(format),"revision":7,\#(format == 2 ? contents : sheet)}"#.utf8)
}

@Test("A position at the grid origin survives renaming and differs from an empty position")
func placedAtGridOrigin() throws -> Void {
    let board = try BoardFile.parse(positionedBoard(#","position":[0,0]"#), file: "b")
    let round = board.sheets[0].rounds[0]
    let renamed = round.labelling(.picture(round.panels[0].id), BoardLabel("Y")).panels[0]
    #expect(renamed.label == "Y")
    #expect(renamed.position?.x == 0 && renamed.position?.y == 0)
    let grid = Panel(id: renamed.id, label: renamed.label, image: renamed.image, size: renamed.size)
    #expect(!grid.isExactly(renamed))
}

@Test("Position is a single integer pair in format 3, even without comments")
func storedPositionFields() throws -> Void {
    for value in ["null", "[1]", "[0,true]", "[0,1.0]", "[-1,0]", #"[0,"1"]"#, #"[0,400],"position":[0,400]"#] {
        #expect(throws: TackError.self) {
            try BoardFile.parse(positionedBoard(#","position":\#(value)"#), file: "b")
        }
    }
    let utf16 = String(decoding: positionedBoard(""), as: UTF8.self).data(using: .utf16)!
    #expect(throws: TackError.self) { try BoardFile.parse(utf16, file: "b") }
    #expect(throws: TackError.malformedBoard(file: "b", at: ".rounds[0].panels[0].position", problem: "unknown key")) {
        try BoardFile.parse(positionedBoard(#","position":[0,400]"#, format: 2), file: "b")
    }
}

@Test("The stored band moves the following round and can leave it no room")
func storedPositionLayout() throws -> Void {
    let board = try BoardFile.parse(positionedBoard(#","position":[0,400]"#, second: true), file: "b")
    let copy = try BoardFile.parse(BoardFile.encode(board), file: "b")
    #expect(copy.revision.value == 7)
    let layout = BoardLayout(copy.sheets[0])
    #expect(layout.placements[0].slot.minY == 0)
    #expect(layout.placements.map(\.imageFrame.minY) == [448, 676])
    #expect(layout.placements[1].labelFrame.minY == 628)
    #expect(layout.bounds == SceneRect(x: 0, y: 0, width: 200, height: 776))
    #expect(layout.paintOrder.map(\.id) == layout.placements.reversed().map(\.panel.id))
    let last = #","position":[0,9007199254740843]"#
    _ = try BoardFile.parse(positionedBoard(last), file: "b")
    // The later 720-pixel neighbour raises the band from 48 to 60.
    let reason = SheetPosition.Refusal.origin(.y, maximum: 9007199254740831)
    #expect(throws: TackError.malformedBoard(file: "b", at: ".sheets[0].rounds[0].panels[0].position[1]", problem: reason.message)) {
        try BoardFile.parse(positionedBoard(last, wide: true), file: "b")
    }
    #expect(throws: TackError.self) { try BoardFile.parse(positionedBoard(last, second: true), file: "b") }
}
