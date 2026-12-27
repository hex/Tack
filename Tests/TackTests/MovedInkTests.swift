import CoreGraphics
import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// A and B, 200 by 100 pixels each, in a round of their own, with a line on A.
private func paintedBoard() throws -> (board: CommentedBoard, a: PanelID, b: PanelID) {
    let board = try CommentedBoard("A")
    try board.run("add", "Review.tack", "A.png=B")
    let (a, b) = (try board.picture("A"), try board.picture("B"))
    let ink = #"{"revision":2,"ops":[{"op":"create","on":"\#(a)","type":"line","from":[0,50],"to":[200,50]}]}"#
    try Data(ink.utf8).write(to: board.folder.url.appending(path: "ink.json"))
    try board.run("mark", "Review.tack", "ink.json")
    return (board, a, b)
}

private func area(_ rects: [SceneRect]) -> Double { rects.reduce(0) { $0 + $1.size.width * $1.size.height } }

@Test("The ink of a picture goes with it, cut as it was painted, and the rest of the sheet keeps its own")
func inkGoesWithItsPicture() throws -> Void {
    let (board, a, b) = try paintedBoard()
    let before = try readSnapshot(board.url.path)
    var overlay = MarkOverlay<Int, Int>()
    _ = overlay.accept(before.board.sheets[0], of: before, fit: false)
    let painted = try #require(overlay.pending)
    #expect(MovedInk(of: painted, on: painted.layout) == nil)

    let sheet = before.board.sheets[0]
    let position = try SheetPosition(x: 40, y: 400, image: SheetSize(width: 200, height: 100)!, band: 48)
    let moved = try sheet.picturePreview(positions: [a: position])
    let ink = try #require(MovedInk(of: painted, on: moved))
    let own = MovedInk.Piece(
        painted: SceneRect(x: 0, y: 48, width: 200, height: 100), shown: SceneRect(x: 40, y: 448, width: 200, height: 100))
    #expect(ink.pieces(of: a) == [own])
    #expect(ink.pieces(of: b) == [])
    // A tile's bitmap reaches past the picture and moves as far.
    #expect(own.place(of: SceneRect(x: -16, y: -16, width: 512, height: 512)) == SceneRect(x: 24, y: 384, width: 512, height: 512))
    #expect(own.cut(to: SceneRect(x: 120, y: 0, width: 120, height: 120)) == MovedInk.Piece(
        painted: SceneRect(x: 120, y: 48, width: 80, height: 72), shown: SceneRect(x: 160, y: 448, width: 80, height: 72)))
    #expect(own.cut(to: SceneRect(x: 200, y: 0, width: 120, height: 120)) == nil)

    let square = SceneRect(x: 0, y: 0, width: 480, height: 480), ground = ink.ground(in: square)
    #expect(area(ground) == 480 * 480 - 200 * 100)
    #expect(!ground.contains { overlaps($0, own.painted) })
    for (index, rect) in ground.enumerated() { #expect(!ground[(index + 1)...].contains { overlaps($0, rect) }) }
    let below = SceneRect(x: 0, y: 480, width: 480, height: 480)
    #expect(ink.ground(in: below) == [below])
}

@Test("A picture made larger has its ink larger, and one turned has none until that is painted")
func inkOfTransformedPicture() throws -> Void {
    let (board, a, _) = try paintedBoard()
    let snapshot = try readSnapshot(board.url.path), sheet = snapshot.board.sheets[0]
    var overlay = MarkOverlay<Int, Int>()
    _ = overlay.accept(sheet, of: snapshot, fit: false)
    let painted = try #require(overlay.pending)
    let size = PixelSize(width: 200, height: 100)!
    let larger = try sheet.picturePreview(transforms: [a: PictureTransform(source: size, scale: 1.5)])
    #expect(MovedInk(of: painted, on: larger)?.pieces(of: a) == [MovedInk.Piece(
        painted: SceneRect(x: 0, y: 48, width: 200, height: 100), shown: SceneRect(x: 0, y: 48, width: 300, height: 150))])
    let turned = try #require(MovedInk(of: painted, on: try sheet.picturePreview(transforms: [a: PictureTransform(source: size).turnedRight()])))
    #expect(turned.pieces(of: a) == [])
    #expect(area(turned.ground(in: SceneRect(x: 0, y: 0, width: 200, height: 200))) == 200 * 200 - 200 * 100)
}

@Test("The marks on the screen stay after the pictures moved, where that is asked for, until the next ones are ready")
func inkStaysAsPicturesMove() throws -> Void {
    let (board, a, _) = try paintedBoard()
    let before = try readSnapshot(board.url.path)
    let camera = Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))
    let viewport = Viewport(size: ViewSize(width: 400, height: 400), backingScale: 1)
    func show(_ overlay: inout MarkOverlay<Int, Int>) {
        _ = overlay.plan(camera: camera, viewport: viewport)
        for request in overlay.takeRequests(limit: 64) { _ = overlay.prepared(request.key, .success(1)) }
        overlay.uploadsCompleted(overlay.upload(while: { _ in true }) { $0 }, failure: nil)
        _ = overlay.plan(camera: camera, viewport: viewport)
    }
    var overlay = MarkOverlay<Int, Int>()
    _ = overlay.accept(before.board.sheets[0], of: before, fit: false)
    show(&overlay)
    #expect(overlay.displayed?.number == 0)
    try #require(try board.edit(at: 3, #"{"op":"place","id":"\#(a)","position":[40,0]}"#).status == 0)
    let after = try readSnapshot(board.url.path)
    var other = overlay
    _ = other.accept(after.board.sheets[0], of: after, fit: false)
    #expect(other.displayed == nil)

    _ = overlay.accept(after.board.sheets[0], of: after, fit: false, movingInk: true)
    #expect(overlay.displayed?.number == 0 && overlay.expected == 1)
    #expect(overlay.plan(camera: camera, viewport: viewport).draws.count == 1)
    show(&overlay)
    #expect(overlay.displayed?.number == 1)

    let elsewhere = BoardSheet(id: .generate(), name: SheetName("Other")!, rounds: after.board.sheets[0].rounds, marks: after.board.sheets[0].marks)
    _ = overlay.accept(elsewhere, of: after, fit: false, movingInk: true)
    #expect(overlay.displayed == nil)
}

@Test("A tile of a mirrored picture that is turned right has the last pixel of its row on top")
func uprightPreviewPixels() throws -> Void {
    var bytes: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255]
    let image = try #require(bytes.withUnsafeMutableBytes { canvasContext(data: $0.baseAddress, width: 2, height: 1)?.makeImage() })
    let transform = try PictureTransform(source: PixelSize(width: 2, height: 1)!).mirroredHorizontally().turnedRight()
    let upright = try #require(SheetPreview.upright(image, as: transform))
    try #require(upright.width == 1 && upright.height == 2)
    var pixels = [UInt8](repeating: 0, count: 8)
    try pixels.withUnsafeMutableBytes { buffer in
        let context = try #require(canvasContext(data: buffer.baseAddress, width: 1, height: 2))
        context.draw(upright, in: CGRect(x: 0, y: 0, width: 1, height: 2))
    }
    #expect(pixels == [0, 255, 0, 255, 255, 0, 0, 255])
}
