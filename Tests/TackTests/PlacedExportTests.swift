import CoreGraphics
import Foundation
import ImageIO
@testable import TackCore
import Testing
import UniformTypeIdentifiers

struct PlacedPNG {
    let receipt: ExportReceipt
    let bytes: [UInt8]

    init(_ board: CommentedBoard, _ selection: ExportSelection, marks: Bool = true) throws {
        let url = board.folder.url.appending(path: UUID().uuidString + ".png")
        let result = try board.opened.export(selection, from: board.identity, drawingMarks: marks, to: url)
        receipt = result
        let size = try #require(PixelSize(width: result.width, height: result.height))
        let image = try openImage(atPath: url.path, size: size).get()
        var pixels = [UInt8](repeating: 0, count: size.width * size.height * 4)
        pixels.withUnsafeMutableBytes { flattenOntoCanvas(image, into: $0) }
        bytes = pixels
    }

    func rgb(_ x: Int, _ y: Int) -> [UInt8] {
        let offset = 4 * (y * receipt.width + x)
        return Array(bytes[offset..<(offset + 3)])
    }
}

func exportLine(on panel: PanelID?, from x: Double, to end: Double, y: Double, color: String, width: Double) -> Mark {
    let segment = MarkSegment(from: MarkPoint(x: x, y: y)!, to: MarkPoint(x: end, y: y)!)!
    let stroke = Stroke(width: MarkLength(width)!, color: MarkColor(color)!)
    return Mark(id: .generate(), panel: panel, shape: .line(segment, stroke))
}

func exportMarks(_ marks: [Mark], on board: CommentedBoard) throws -> Void {
    let read = try board.onDisk
    try BoardFile.encode(read.putting(read.sheets[0].with(marks: marks))).write(to: URL(filePath: board.file))
}

@Test("A sheet includes the band and excludes comments. The panel retains the four native corners")
func placedExportCorners() throws -> Void {
    let board = try CommentedBoard(of: [])
    let context = try #require(canvasContext(data: nil, width: 6, height: 4))
    context.setFillColor(red: 1, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 6, height: 4))
    for (x, y, red, green, blue) in [(1, 2, 1, 0, 0), (3, 2, 0, 1, 0), (1, 1, 0, 0, 1), (3, 1, 1, 1, 0)] {
        context.setFillColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1)
        context.fill(CGRect(x: x, y: y, width: 2, height: 1))
    }
    let file = board.folder.url.appending(path: "a.png")
    let png = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(png, try #require(context.makeImage()), nil)
    try #require(CGImageDestinationFinalize(png))
    try board.run("add", "Review.tack", "a.png=A")
    let a = try board.picture("A")
    let place = #"{"op":"place","id":"\#(a)","position":[10,20]}"#
    let pose = #"{"op":"transform","id":"\#(a)","crop":[1,1,4,2],"flipX":true,"quarterTurns":1,"scale":2}"#
    try #require(try board.edit(at: 1, place, pose).status == 0)
    let sheet = try PlacedPNG(board, .board(width: ExportWidth(14)!))
    #expect(sheet.receipt.width == 14 && sheet.receipt.height == 76)
    #expect(sheet.rgb(10, 67) == [30, 30, 30])
    #expect(sheet.rgb(10, 68) != [30, 30, 30])
    // The same picture alone has its band above the four corners as the sheet shows them, turned, mirrored and twice as large.
    let alone = try PlacedPNG(board, .pictures([a], upTo: ExportWidth(4)!))
    try #require(alone.receipt.width == 4 && alone.receipt.height == 56)
    #expect(alone.rgb(0, 47) == [30, 30, 30])
    #expect([alone.rgb(0, 48), alone.rgb(3, 48), alone.rgb(0, 55), alone.rgb(3, 55)] ==
            [[255, 255, 0], [0, 255, 0], [0, 0, 255], [255, 0, 0]])
    // Neither has the comment, nor does the one change the other.
    try board.comment([5: "A"])
    #expect(try PlacedPNG(board, .board(width: ExportWidth(14)!)).bytes == sheet.bytes)
    #expect(try PlacedPNG(board, .pictures([a], upTo: ExportWidth(4)!)).bytes == alone.bytes)
    let panel = try PlacedPNG(board, .panel(a))
    try #require(panel.receipt.width == 2 && panel.receipt.height == 4)
    #expect([panel.rgb(0, 0), panel.rgb(1, 0), panel.rgb(0, 3), panel.rgb(1, 3)] ==
            [[255, 255, 0], [0, 255, 0], [0, 0, 255], [255, 0, 0]])
    try exportMarks([exportLine(on: nil, from: 0, to: 14, y: 75, color: "#ffffff", width: 2)], on: board)
    #expect(try PlacedPNG(board, .panel(a)).rgb(1, 3) == [255, 255, 255])
    #expect(try PlacedPNG(board, .panel(a), marks: false).bytes == panel.bytes)
}

@Test("A covered attachment returns in an isolated panel while a blank upper band masks the sheet")
func isolatedPanelInk() throws -> Void {
    let board = try transformBoard([6, 6], height: 4)
    let ids = try board.onDisk.panels.map(\.id)
    let ops = ids.map { #"{"op":"place","id":"\#($0)","position":[10,20]}"# }
    try #require(try board.edit(at: 7, ops[0], ops[1]).status == 0)
    try exportMarks([exportLine(on: ids[0], from: 0, to: 6, y: 1.5, color: "#ffffff", width: 1)], on: board)
    #expect(try PlacedPNG(board, .board(width: ExportWidth(16)!)).rgb(12, 69) != [255, 255, 255])
    #expect(try PlacedPNG(board, .panel(ids[0])).rgb(2, 1) == [255, 255, 255])
    try #require(try board.edit(at: 9, #"{"op":"place","id":"\#(ids[1])","position":[10,30]}"#).status == 0)
    #expect(try PlacedPNG(board, .board(width: ExportWidth(16)!)).rgb(12, 69) == [30, 30, 30])
}
