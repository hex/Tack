@testable import TackCore
@testable import TackViewer
import Testing

private let inkCamera = Camera(scale: 8, offset: DevicePoint(x: 0, y: 0))
private let inkViewport = Viewport(size: ViewSize(width: 400, height: 240), backingScale: 2)

private func paintedSheet(_ snapshot: BoardSnapshot, overlay: inout TestOverlay) throws -> DrawnBoard {
    let sheet = snapshot.board.sheets[0]
    _ = overlay.accept(sheet, of: snapshot, fit: false)
    let plan = settle(&overlay, camera: inkCamera, viewport: inkViewport)
    let displayed = try #require(plan.displayed)
    try #require(plan.drawsOwnTiles(of: displayed.number))
    return DrawnBoard(layout: displayed.layout, projection: plan.projection, viewport: inkViewport)
}

@Test("A mirror of an 8 by 8 retires frame 42 even though the band and image stay put")
func mirroredInkPresentation() throws -> Void {
    let folder = try transformBoard([8], height: 8)
    let id = try folder.onDisk.panels[0].id
    let line = exportLine(on: id, from: 1, to: 2, y: 2, color: "#ff0000", width: 1)
    try exportMarks([line], on: folder)
    let before = try readSnapshot(folder.url.path)
    var overlay = TestOverlay()
    for _ in 0..<12 { _ = overlay.accept(before.board.sheets[0], of: before, fit: false) }
    let old = try paintedSheet(before, overlay: &overlay)
    try #require(overlay.displayed?.number == 12)
    var ink = PresentedInk()
    let clip = DevicePixelRect(left: 0, top: 0, right: 64, bottom: 448)
    ink.present(sequence: 42, folder: before.folderID, sheet: before.board.sheets[0].id, generation: 12, board: old, clips: [clip])

    let mirror = #"{"op":"transform","id":"\#(id)","flipX":true}"#
    try #require(try folder.edit(at: 8, mirror).status == 0)
    let after = try readSnapshot(folder.url.path)
    let sheet = after.board.sheets[0]
    _ = overlay.accept(sheet, of: after, fit: false)
    #expect(overlay.expected == 13)
    #expect(overlay.displayed == nil)
    let plan = overlay.plan(camera: inkCamera, viewport: inkViewport)
    #expect(plan.draws.isEmpty)
    let board = DrawnBoard(layout: BoardLayout(sheet), projection: plan.projection, viewport: inkViewport)
    func press(_ x: Double, coming: Bool = true) -> MarkPress {
        MarkPress.resolve(at: ViewPoint(x: x, y: 200), in: board, sheet: sheet, folder: after.folderID,
                          generation: 13, ink: ink, isInkComing: coming)
    }
    // (1.5, 2) becomes (6.5, 2), or (52, 400) in device pixels below the 48-pixel band.
    #expect(press(6) == .place(.image(id)))
    #expect(press(26) == .wait)
    #expect(press(26, coming: false) == .place(.image(id)))
    let ready = settle(&overlay, camera: inkCamera, viewport: inkViewport)
    try #require(ready.drawsOwnTiles(of: 13) && !ready.draws.isEmpty)
    let left = DevicePixelRect(left: 0, top: 0, right: 52, bottom: 448)
    ink.present(sequence: 43, folder: after.folderID, sheet: sheet.id, generation: 13, board: board, clips: [left])
    #expect(press(26) == .wait)
    ink.present(sequence: 44, folder: after.folderID, sheet: sheet.id, generation: 13, board: board, clips: [clip])
    ink.present(sequence: 42, folder: before.folderID, sheet: sheet.id, generation: 12, board: old, clips: [clip])
    #expect(press(26) == .mark(line.id))
    let shifted = Projection(camera: Camera(scale: 8, offset: DevicePoint(x: 8, y: 0)))
    let moved = DrawnBoard(layout: board.layout, projection: shifted, viewport: inkViewport)
    ink.present(sequence: 45, folder: after.folderID, sheet: sheet.id, generation: 13, board: moved, clips: [clip])
    #expect(press(6) == .wait)
    #expect(press(26) == .wait)
    // The same generation number cannot lend its clips to another mapping.
    ink.present(sequence: 46, folder: after.folderID, sheet: sheet.id, generation: 13, board: old, clips: [clip])
    #expect(press(26) == .wait)
    #expect(press(6) == .place(.image(id)))
}

@Test("Placing the grid picture in its slot hides the lower line and its handle without moving a frame")
func coveredInkPresentation() throws -> Void {
    let folder = try transformBoard([8, 8], height: 8)
    let panels = try folder.onDisk.panels
    let a = panels[0].id, b = panels[1].id
    let line = exportLine(on: a, from: 1, to: 8, y: 2, color: "#ff0000", width: 1)
    try exportMarks([line], on: folder)
    let placeA = #"{"op":"place","id":"\#(a)","position":[88,0]}"#
    try #require(try folder.edit(at: 8, placeA).status == 0)
    let before = try readSnapshot(folder.url.path)
    var overlay = TestOverlay()
    let old = try paintedSheet(before, overlay: &overlay)
    let placeB = #"{"op":"place","id":"\#(b)","position":[88,0]}"#
    try #require(try folder.edit(at: 9, placeB).status == 0)
    let after = try readSnapshot(folder.url.path)
    let sheet = after.board.sheets[0]
    _ = overlay.accept(sheet, of: after, fit: false)
    #expect(overlay.displayed == nil)
    let board = DrawnBoard(layout: BoardLayout(sheet), projection: old.projection, viewport: inkViewport)
    #expect(board.layout.placements.map(\.imageFrame) == old.layout.placements.map(\.imageFrame))
    let clip = DevicePixelRect(left: 704, top: 384, right: 768, bottom: 448)
    var ink = PresentedInk()
    ink.present(sequence: 42, folder: before.folderID, sheet: sheet.id, generation: 0, board: old, clips: [clip])
    func press(_ x: Double, on frame: DrawnBoard, in snapshot: BoardSnapshot, generation: Int) -> MarkPress {
        MarkPress.resolve(at: ViewPoint(x: x, y: 200), in: frame, sheet: snapshot.board.sheets[0],
                          folder: snapshot.folderID, generation: generation, ink: ink, selected: line.id)
    }
    #expect(press(356, on: old, in: before, generation: 0) == .handle(line.id, .start))
    // It ends on the right edge of A, which no pixel of A covers.
    #expect(press(384, on: old, in: before, generation: 0) == .handle(line.id, .end))
    let cut = DevicePixelRect(left: 713, top: 384, right: 768, bottom: 448)
    ink.present(sequence: 43, folder: before.folderID, sheet: sheet.id, generation: 0, board: old, clips: [cut])
    #expect(press(356, on: old, in: before, generation: 0) == .handle(line.id, .start))
    #expect(press(364, on: old, in: before, generation: 0) == .mark(line.id))
    let ready = settle(&overlay, camera: inkCamera, viewport: inkViewport)
    try #require(ready.drawsOwnTiles(of: 1) && !ready.draws.isEmpty)
    ink.present(sequence: 44, folder: after.folderID, sheet: sheet.id, generation: 1, board: board, clips: [clip])
    #expect(press(356, on: board, in: after, generation: 1) == .place(.image(b)))
    #expect(press(368, on: board, in: after, generation: 1) == .place(.image(b)))
    #expect(press(384, on: board, in: after, generation: 1) == .place(.ground))
}
