import CoreGraphics
import Foundation
@testable import TackCore
import Testing
import UniformTypeIdentifiers

@Test("A pin keeps the original pixels and its drawing after Send, a move to another sheet and deletion")
func cropAfterPictureDeletion() throws {
    let board = try CommentedBoard("B")
    let context = try #require(canvasContext(data: nil, width: 922, height: 2054))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 922, height: 2054))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 2004, width: 922, height: 50))
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: 80, y: 1954, width: 842, height: 50))
    let source = try #require(context.makeImage())
    try encoded([source], as: .png).write(to: board.folder.url.appending(path: "A.png"))
    try board.run("add", "Review.tack", "A.png=A")
    try board.run("add", "Review.tack", "--new-sheet", "Other", "B.png=C")
    try board.comment([4: "B"])
    let id = try board.picture("A")
    let box = MarkBox(from: MarkPoint(x: 30, y: 30)!, to: MarkPoint(x: 60, y: 90)!)!
    let ink = Stroke(width: MarkLength(6)!, color: MarkColor("#ffffff")!)
    let folder = try board.opened
    _ = try folder.addComment("Here", on: id, seen: board.shown("A"), at: CommentPixel(x: 40, y: 60), drawings: [.rect(box, ink)])
    try board.send()
    let other = try board.onDisk.sheets[1].id
    let moved = try board.edit(at: 9, #"{"op":"move","panels":["\#(id)"],"to":"\#(other)"}"#)
    try #require(moved.status == 0)
    let deleted = try board.edit(at: 10, on: "Other", #"{"op":"deletePanel","panels":["\#(id)"]}"#)
    try #require(deleted.status == 0)
    let before = try board.bytes
    let output = board.folder.url.appending(path: "pin.png")
    let receipt = try folder.cropComment(5, to: output)
    #expect(receipt.output == output.filePath)
    #expect(receipt.crop == [0, 0, 168, 188])
    let png = try decoded(Data(contentsOf: output))
    try #require(png.type == "public.png" && png.width == 168 && png.pixels.count == 168 * 188)
    #expect(png.pixels[10 * 168 + 10] == [255, 0, 0, 255])
    #expect(png.pixels[70 * 168 + 100] == [0, 255, 0, 255])
    #expect(png.pixels[187 * 168 + 167] == [0, 0, 255, 255])
    #expect(png.pixels[60 * 168 + 30] == [255, 255, 255, 255])
    #expect(try board.bytes == before)
}

@Test("A changed byte or a missing image refuses a crop without leaving an output")
func cropChecksStoredBytes() throws {
    let board = try CommentedBoard("A")
    let folder = try board.opened
    let target = try board.shown("A")
    _ = try folder.addComment("Here", on: board.picture("A"), seen: target, at: CommentPixel(x: 180, y: 90))
    let stored = URL(filePath: folder.path(of: target.image))
    let output = board.folder.url.appending(path: "pin.png")
    let original = try listing(board.folder.url.filePath)
    var bytes = try Data(contentsOf: stored)
    bytes[bytes.count / 2] ^= 1
    try bytes.write(to: stored)
    #expect(throws: TackError.imageAltered(path: stored.filePath)) { try folder.cropComment(1, to: output) }
    try FileManager.default.removeItem(at: stored)
    #expect(throws: TackError.imageNotFound(path: stored.filePath)) { try folder.cropComment(1, to: output) }
    #expect(try listing(board.folder.url.filePath) == original)
}

@Test("Only pins have crops, and the PNG needs a new path outside a board")
func cropOutputRules() throws {
    let board = try CommentedBoard("A")
    let folder = try board.opened
    try board.comment([5: "A"])
    let output = board.folder.url.appending(path: "pin.png")
    #expect(throws: TackError.comments(.pixel(5), board: folder.path)) { try folder.cropComment(5, to: output) }
    _ = try folder.addComment("Here", on: board.picture("A"), seen: board.shown("A"), at: CommentPixel(x: 180, y: 90))
    let inside = board.url.appending(path: "images/pin.png")
    #expect(throws: TackError.outputInBoard(output: inside.filePath, board: folder.path)) { try folder.cropComment(6, to: inside) }
    let receipt = try folder.cropComment(6, to: output)
    #expect(receipt.crop == [52, 0, 148, 100])
    let saved = try Data(contentsOf: output)
    #expect(throws: TackError.outputExists(output: output.filePath)) { try folder.cropComment(6, to: output) }
    #expect(try Data(contentsOf: output) == saved)
}

@Test("tack comments --crop writes the pixels around a pin and prints where they are, and says of a comment on the whole picture and of a number the board does not have what to choose instead")
func cropCommand() throws {
    let board = try CommentedBoard("A")
    try board.comment([5: "A"])
    _ = try board.opened.addComment("Here", on: board.picture("A"), seen: board.shown("A"), at: CommentPixel(x: 180, y: 90))
    let before = try board.bytes
    let written = try tack("comments", "Review.tack", "--crop", "6", "pin.PNG", in: board.folder)
    let output = board.folder.path("pin.PNG")
    #expect(written.status == 0 && written.stderr == "")
    #expect(try JSONSerialization.jsonObject(with: Data(written.stdout.utf8)) as? NSDictionary
        == ["output": output, "crop": [52, 0, 148, 100]] as NSDictionary)
    let png = try decoded(Data(contentsOf: URL(filePath: output)))
    #expect(png.type == "public.png" && png.width == 148 && png.pixels.count == 148 * 100)
    let list = "tack comments '\(board.url.filePath)'"
    for (number, code, message) in [
        ("5", "invalid-comment", "Comment 5 covers the whole picture and has no crop. Choose a comment with a pin."),
        ("7", "comment-changed", "No comment 7 on this board. Run \(list) and choose a pin."),
    ] {
        #expect(try tack("comments", "--crop", number, "Review.tack", "other.png", in: board.folder) == CommandResult(
            status: 1, stdout: "", stderr: errorLine(code, message)))
    }
    #expect(try !FileManager.default.fileExists(atPath: board.folder.path("other.png")) && board.bytes == before)
}
