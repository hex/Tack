@testable import TackCore
@testable import TackViewer
import Testing

private let placedView = Viewport(size: ViewSize(width: 480, height: 600), backingScale: 1)

/// One row of 200 by 100 pictures, with a blank 48 pixel band on each.
private func placedRow(_ origins: [(Int, Int)?]) throws -> DrawnBoard {
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let size = SheetSize(width: 200, height: 100)!
    let panels = try origins.map { point in
        let position = try point.map { try SheetPosition(x: $0.0, y: $0.1, image: size, band: 48) }
        return Panel(id: .generate(), label: nil, image: image, size: PixelSize(width: 200, height: 100)!, position: position)
    }
    let round = Round(id: .generate(), columns: ColumnCount(panels.count)!, panels: panels)!
    let camera = Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))
    return DrawnBoard(layout: BoardLayout(rounds: [round]), projection: Projection(camera: camera), viewport: placedView)
}

private func rowSheet(_ board: DrawnBoard) -> BoardSheet {
    let places = board.layout.placements
    let round = Round(id: places[0].roundID, columns: ColumnCount(places.count)!, panels: places.map(\.panel))!
    return BoardSheet(id: .initial, name: .initial, rounds: [round], marks: [])
}

@Test("A at [0,400] leaves its reorder gap at zero and takes selection only at the displayed picture")
func placedGapAndSelection() throws -> Void {
    let board = try placedRow([(0, 400)])
    let sheet = rowSheet(board)
    let grid = CellGrid(layout: board.layout)
    let a = sheet.rounds[0].panels[0].id
    #expect(grid.pictureGap(at: ScenePoint(x: 10, y: 48))?.bar == SceneRect(x: 0, y: 0, width: 0, height: 148))
    #expect(grid.roundGap(at: 100)?.bar.minY == 148)
    #expect(board.place(at: ViewPoint(x: 10, y: 48)) == .ground)
    let picture = board.layout.placements[0]
    #expect(!grid.touches(picture, in: SceneRect(x: 0, y: 48, width: 10, height: 10)))
    #expect(grid.touches(picture, in: SceneRect(x: 0, y: 448, width: 10, height: 10)))
    let folder = FileID(device: 1, inode: 1)
    var selection = BoardSelection()
    selection.read(sheet, in: folder)
    selection.press(at: ViewPoint(x: 0, y: 48), in: board, holding: .shift, clicks: 1)
    _ = selection.drag(to: ViewPoint(x: 10, y: 58), in: board)
    #expect(selection.pictures.isEmpty)
    selection.cancelPress()
    selection.press(at: ViewPoint(x: -1, y: 448), in: board, holding: .shift, clicks: 1)
    _ = selection.drag(to: ViewPoint(x: 10, y: 458), in: board)
    #expect(selection.pictures == [a])
    selection.cancelPress()
    selection.press(at: ViewPoint(x: 10, y: 448), in: board, holding: .none, clicks: 1)
    let here = ViewPoint(x: 20, y: 448)
    _ = selection.drag(to: here, in: board)
    #expect(selection.gapBar(at: here, in: board, over: .board) == nil)
    #expect(selection.gapBar(at: ViewPoint(x: 10, y: 48), in: board, over: .board)?.minY == 0)
}

@Test("A placed above grid B wins even on its blank band, until B takes the same position explicitly")
func placedPaintAndPress() throws -> Void {
    let board = try placedRow([(280, 0), nil])
    let sheet = rowSheet(board)
    let pair = sheet.rounds[0]
    let (a, b) = (pair.panels[0], pair.panels[1])
    #expect(board.projection.placementsInView(of: board.layout, in: placedView).map(\.placement.panel.id) == [b.id, a.id])
    #expect(board.projection.visibleImages(of: board.layout, in: placedView).map(\.panel.id) == [b.id, a.id])
    #expect(board.place(at: ViewPoint(x: 281, y: 47)) == .band(a.id))
    #expect(board.place(at: ViewPoint(x: 281, y: 48)) == .image(a.id))
    #expect(board.place(at: ViewPoint(x: 480, y: 48)) == .ground)
    let folder = FileID(device: 1, inode: 1)
    var selection = BoardSelection()
    selection.read(sheet, in: folder)
    selection.press(at: ViewPoint(x: 270, y: 48), in: board, holding: .shift, clicks: 1)
    _ = selection.drag(to: ViewPoint(x: 290, y: 58), in: board)
    #expect(selection.pictures == [a.id])
    selection.cancelPress()
    let press = ViewPoint(x: 281, y: 48)
    selection.press(at: press, in: board, holding: .none, clicks: 1)
    let both = Round(id: pair.id, columns: pair.columns, panels: [a, b.placed(at: a.position)])!
    let next = sheet.with(rounds: [both])
    selection.read(next, in: folder)
    #expect(!selection.isPressing)
    let drawn = DrawnBoard(layout: BoardLayout(next), projection: board.projection, viewport: placedView)
    #expect(drawn.place(at: press) == .image(b.id))
}

@Test("Next steps A to B without motion, then 280 to C. Left from C lands on exposed B")
func coincidentPanelSteps() throws -> Void {
    let board = try placedRow([nil, (0, 0), (280, 0)])
    let sheet = rowSheet(board)
    let ids = sheet.rounds[0].panels.map(\.id)
    let grid = CellGrid(layout: board.layout)
    var selection = BoardSelection()
    selection.read(sheet, in: FileID(device: 1, inode: 1))
    selection.select(.picture(ids[2]))
    selection.move(.left, extending: false)
    #expect(selection.pictures == [ids[1]])
    let start = Camera(scale: 1, offset: DevicePoint(x: 140, y: 200))
    var view = ViewCamera(start)
    view.receive(.step(.next))
    view.receive(.step(.next))
    let frame = view.frame(at: MediaTime(seconds: 1), in: placedView, bounds: board.layout.bounds, cells: grid)
    #expect(frame.offset.x == -140)
    var motion = CameraMotion(start)
    motion.step(.next, cells: grid, in: placedView)
    #expect(motion.target == start && motion.landedPicture == ids[1])
    #expect(grid.position(nearest: ScenePoint(x: 100, y: 100), landed: motion.landedPicture) == 1)
    motion.step(.next, cells: grid, in: placedView)
    #expect(motion.target.offset.x == -140 && motion.landedPicture == ids[2])
    motion.step(.next, cells: grid, in: placedView)
    #expect(motion.target.offset.x == -140 && motion.landedPicture == ids[2])
    motion.flip(.left, cells: grid, in: placedView)
    #expect(motion.target == start && motion.landedPicture == ids[1])
    motion.step(.previous, cells: grid, in: placedView)
    #expect(motion.target == start && motion.landedPicture == ids[0])
    motion.pan(by: ViewVector(dx: 10, dy: 0), in: placedView)
    #expect(motion.landedPicture == nil)
}
