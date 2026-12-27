import CoreGraphics
import Foundation
import ImageIO
@testable import TackCore
import UniformTypeIdentifiers

// comments-fixture seed|pin|send <board.tack>
//
// seed makes a board at an unused path: one picture of 922x2054, A Today, and three comments on the whole of it at revision 7.
// 1 and 2 were sent in batches 1 and 2, which are claimed, and 5 is not sent.
// pin makes the same board, but with 5 on the pixel (40, 60) of the picture.
// send sends every comment of a board that is not sent, as the window's Send does, and prints the batch and who gets it.
// Each exits 0 only once that is done.

enum Failure: Error {
    case noImage(String)
    case nothingToSend
}

func writePicture(to url: URL) throws {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil, width: 922, height: 2054, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Failure.noImage(url.filePath) }
    context.setFillColor(red: 0.9, green: 0.88, blue: 0.84, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 922, height: 2054))
    context.setFillColor(red: 0.35, green: 0.3, blue: 0.3, alpha: 1)
    context.fill(CGRect(x: 120, y: 700, width: 680, height: 620))
    guard let image = context.makeImage(),
          let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw Failure.noImage(url.filePath) }
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { throw Failure.noImage(url.filePath) }
}

/// Comment 5 is on `pixel`, or on the whole picture without one.
func seed(_ url: URL, with pixel: CommentPixel? = nil) throws {
    let picture = FileManager.default.temporaryDirectory.appending(path: "comments-fixture-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: picture) }
    try writePicture(to: picture)
    let folder = try BoardFolder.create(at: url)
    let added = try folder.addRound([ImportRequest(source: picture, label: "A Today")], columns: ColumnCount(1)!)
    let panel = added.round.panels[0].id
    let pictures = CommentTarget.pictures(in: added.board.sheets)
    let target = pictures[panel]!
    func comment(_ number: Int64, _ text: String, _ state: Comment.State, at pixel: CommentPixel? = nil) -> Comment {
        Comment(number: number, panel: panel, at: pixel, text: text, drawings: [], state: state)
    }
    let comments = try Comments(
        nextNumber: 6, nextBatch: 3,
        items: [
            comment(1, "Less contrast.", .sent(batch: 1, target: target)),
            comment(2, "Try a warmer grey.", .sent(batch: 2, target: target)),
            comment(5, "Soften this shadow.", .open, at: pixel),
        ],
        batches: [
            CommentBatch(number: 1, sentRevision: Revision(3), items: [1], claimedRevision: Revision(4)),
            CommentBatch(number: 2, sentRevision: Revision(5), items: [2], claimedRevision: Revision(6)),
        ],
        targets: pictures, revision: Revision(7))
    let board = Board(revision: Revision(7), sheets: added.board.sheets, comments: comments)
    try BoardFile.encode(board).write(to: URL(filePath: folder.boardFile), options: .atomic)
    print("\(try folder.read().revision)")
}

func send(_ url: URL) throws {
    let folder = try BoardFolder.open(at: url)
    let board = try folder.read()
    let reviewed = try board.comments.review(in: CommentTarget.pictures(in: board.sheets))
    guard let sent = try folder.sendComments(reviewed) else { throw Failure.nothingToSend }
    print("batch \(sent.batch) at revision \(sent.board.revision), \(sent.delivery)")
    print(sent.message)
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 2, let verb = arguments.first, let path = arguments.last, ["seed", "pin", "send"].contains(verb) else {
    FileHandle.standardError.write(Data("usage: comments-fixture seed|pin|send <board.tack>\n".utf8))
    exit(2)
}
do {
    let url = URL(filePath: path).absoluteURL
    switch verb {
    case "seed": try seed(url)
    case "pin": try seed(url, with: CommentPixel(x: 40, y: 60))
    default: try send(url)
    }
} catch {
    FileHandle.standardError.write(Data("\((error as? TackError)?.message ?? "\(error)")\n".utf8))
    exit(1)
}
