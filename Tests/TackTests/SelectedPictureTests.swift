import Foundation
@testable import TackCore
import Testing

@Test("C and A keep their sheet positions and the crossing line, without B or its mark")
func selectedPictureGap() throws -> Void {
    let board = try CommentedBoard("ABC")
    let ids = try board.onDisk.panels.map(\.id)
    let ops = zip(ids, [100, 380, 660]).map { id, x in
        #"{"op":"place","id":"\#(id)","position":[\#(x),200]}"#
    }
    try #require(try board.edit(at: 1, ops[0], ops[1], ops[2]).status == 0)
    try exportMarks([exportLine(on: nil, from: 0, to: 900, y: 270, color: "#ff0000", width: 4),
                     exportLine(on: ids[1], from: 0, to: 200, y: 22, color: "#ffffff", width: 4)], on: board)
    let selected = [ids[2], ids[0]]
    let saved = try board.bytes
    let png = try PlacedPNG(board, .pictures(selected, upTo: ExportWidth(760)!))
    try #require(png.receipt.width == 760 && png.receipt.height == 148)
    #expect(png.rgb(380, 70) == [255, 0, 0])
    #expect(png.rgb(380, 90) == [30, 30, 30])
    let large = try PlacedPNG(board, .pictures(selected, upTo: ExportWidth(2000)!))
    #expect(large.receipt.width == 2000 && large.receipt.height == 389)
    #expect(try board.bytes == saved)
    try #require(try board.edit(at: 3, #"{"op":"deletePanel","panels":["\#(ids[0])"]}"#).status == 0)
    let url = board.folder.url.appending(path: "missing.png")
    let folder = try board.opened
    let read = try board.onDisk
    let place = read.place(of: read.sheets[0], at: folder.path)
    #expect(throws: TackError.panelNotFound(id: ids[0], place: place)) {
        try folder.export(.pictures(selected, upTo: ExportWidth(760)!), drawingMarks: true, to: url)
    }
    #expect(!FileManager.default.fileExists(atPath: url.path))
}

@Test("Omitting a cover exposes the selected attachment at its cut-relative coordinates")
func selectedPictureExposure() throws -> Void {
    let board = try CommentedBoard("AB")
    let ids = try board.onDisk.panels.map(\.id)
    let ops = ids.map { #"{"op":"place","id":"\#($0)","position":[100,200]}"# }
    try #require(try board.edit(at: 1, ops[0], ops[1]).status == 0)
    try exportMarks([exportLine(on: ids[0], from: 0, to: 200, y: 50, color: "#ffffff", width: 4)], on: board)
    let cap = ExportWidth(200)!
    #expect(try PlacedPNG(board, .pictures([ids[0]], upTo: cap)).rgb(100, 98) == [255, 255, 255])
    #expect(try PlacedPNG(board, .pictures(ids, upTo: cap)).rgb(100, 98) != [255, 255, 255])
}
