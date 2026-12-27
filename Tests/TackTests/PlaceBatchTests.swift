import Foundation
@testable import TackCore
import Testing

private struct PlaceBoard {
    let folder: TemporaryFolder
    let id: String
    var file: String { folder.path("Review.tack/board.json") }

    init() throws {
        let folder = try TemporaryFolder()
        try writeImage(folder.path("a.png"), width: 200, height: 100)
        try #require(try tack("new", "Review.tack", in: folder).status == 0)
        try #require(try tack("add", "Review.tack", "a.png=A", in: folder).status == 0)
        let board = try BoardFolder.open(at: folder.url.appending(path: "Review.tack")).read()
        self.folder = folder
        id = board.panels[0].id.rawValue
        try BoardFile.encode(Board(revision: Revision(7), sheets: board.sheets)).write(to: URL(filePath: file))
    }

    func edit(_ revision: Int, _ positions: String...) throws -> CommandResult {
        let ops = positions.map { #"{"op":"place","id":"\#(id)","position":\#($0)}"# }.joined(separator: ",")
        let input = #"{"revision":\#(revision),"ops":[\#(ops)]}"#
        try Data(input.utf8).write(to: folder.url.appending(path: "ops.json"))
        return try tack(["edit", "Review.tack", "-"], in: folder, stdin: folder.path("ops.json"))
    }

    func listedRounds() throws -> [[String: Any]] {
        let result = try tack("list", "Review.tack", in: folder)
        let listing = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        return try #require(listing["rounds"] as? [[String: Any]])
    }
}

@Test("Returning to grid cancels placement in one batch, but a position at the slot alone spends a revision")
func placeAtSlot() throws -> Void {
    let board = try PlaceBoard()
    let before = try fileBytes(board.file)
    let idle = try board.edit(7, "[0,0]", "null")
    let receipt = try #require(try JSONSerialization.jsonObject(with: Data(idle.stdout.utf8)) as? [String: Any])
    #expect(receipt["revision"] as? Int == 7)
    #expect(receipt["results"] as? [[String: [String]]] == [["ids": [board.id]], ["ids": [board.id]]])
    #expect(try fileBytes(board.file) == before)
    #expect(try board.edit(7, "[0,0]").status == 0)
    #expect(try board.edit(7, "[0,0]").error?["error"] == "revision-conflict")
    let saved = try BoardFile.parse(fileBytes(board.file), file: board.file)
    #expect(saved.revision.value == 8 && saved.panels[0].position?.x == 0)
}

@Test("List and append use the placed band, and returning to grid closes the gap")
func listPlacedRound() throws -> Void {
    let board = try PlaceBoard()
    try #require(try board.edit(7, "[0,400]").status == 0)
    try #require(try tack("add", "Review.tack", "a.png=B", in: board.folder).status == 0)
    let rounds = try board.listedRounds()
    try #require(rounds.count == 2)
    let a = try #require((rounds[0]["panels"] as? [[String: Any]])?.first)
    let b = try #require((rounds[1]["panels"] as? [[String: Any]])?.first)
    #expect(a["position"] as? [Int] == [0, 400])
    #expect(a["imageFrame"] as? [String: Int] == ["x": 0, "y": 448, "width": 200, "height": 100])
    #expect(rounds[0]["cellPitch"] as? [String: Int] == ["width": 280, "height": 228])
    #expect((b["labelFrame"] as? [String: Int])?["y"] == 628)
    try #require(try board.edit(9, "null").status == 0)
    let back = try board.listedRounds()
    let grid = try #require((back[0]["panels"] as? [[String: Any]])?.first)
    #expect(grid["position"] == nil)
    #expect((grid["imageFrame"] as? [String: Int])?["y"] == 48)
}

@Test("A bad second place and an append past the last legal band leave the manifest untouched")
func placeRefusals() throws -> Void {
    let board = try PlaceBoard()
    let before = try fileBytes(board.file)
    #expect(try board.edit(7, "[0,true]").error?["error"] == "invalid-edit")
    let far = try board.edit(7, "[0,400]", "[9007199254740991,0]")
    #expect(far.error?["error"] == "invalid-transform")
    #expect(far.stderr.contains(".ops[1].position[0]") && far.stderr.contains("9007199254740791"))
    #expect(try fileBytes(board.file) == before)
    try #require(try board.edit(7, "[0,9007199254740843]").status == 0)
    let last = try fileBytes(board.file)
    let refused = try tack("add", "Review.tack", "a.png=B", in: board.folder)
    #expect(refused.error?["error"] == "invalid-transform")
    #expect(try fileBytes(board.file) == last)
}
