import TackCore
import TackViewer
import Testing

/// Expected values are worked out by hand from the layout rules. Round 1 has 2 columns and three 100 x 200 panels:
/// cells 100 x (48 + 200), pitch 180 x 328. A is at (0, 0), B at (180, 0) and C at (0, 328). Round 2 starts at
/// 2 x 328 = 656 with one 300 x 100 panel: D is at (0, 656).
///
/// The view is 800 x 600 points at 1 device pixel per point, so a camera at scale 1 with offset (400 - x, 300 - y)
/// puts scene point (x, y) at its centre.
private let viewport = Viewport(size: ViewSize(width: 800, height: 600), backingScale: 1)
private let layout = BoardLayout(board: Board.empty
    .appending(Round(id: .generate(), columns: ColumnCount(2)!, panels: (0..<3).map { _ in panel(100, 200) })!)
    .appending(Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel(300, 100)])!))

private func panel(_ width: Int, _ height: Int) -> Panel {
    Panel(
        id: .generate(), label: nil,
        image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "c", count: 64))!, fileExtension: "png")!,
        size: PixelSize(width: width, height: height)!)
}

private func centred(on x: Double, _ y: Double) -> Camera {
    Camera(scale: 1, offset: DevicePoint(x: 400 - x, y: 300 - y))
}

/// The camera of the first frame after `steps`, all taken before it.
private func after(_ steps: PanelStep..., from camera: Camera, on layout: BoardLayout = layout) -> Camera {
    var view = ViewCamera(camera)
    steps.forEach { view.receive(.step($0)) }
    return view.frame(at: MediaTime(seconds: 1), in: viewport, bounds: layout.bounds, cells: CellGrid(layout: layout))
}

@Test("Next and Previous step through every panel in board order, across rows and rounds, keep the same spot of a panel under the centre, and stop at the first and the last")
func stepsInBoardOrder() {
    // The spot 50 right and 100 down from each panel's corner.
    let (a, b, c, d) = (centred(on: 50, 100), centred(on: 230, 100), centred(on: 50, 428), centred(on: 50, 756))
    #expect(after(.next, from: b) == c)
    #expect(after(.next, from: c) == d)
    #expect(after(.previous, from: d) == c)
    #expect(after(.previous, from: c) == b)
    #expect(after(.next, from: d) == d)
    #expect(after(.previous, from: a) == a)
    // 250 right of D's corner is past C, 100 wide: C's right edge comes to the centre, and the next step goes on from C.
    #expect(after(.previous, from: centred(on: 250, 756)) == centred(on: 100, 428))
    #expect(after(.previous, .previous, from: centred(on: 250, 756)) == centred(on: 280, 100))
    // With the centre on no panel, the middle of the panel it lands on comes there: B is 100 x 248 with its label
    // band. (140, 100) is 40 right of A, still in view, and (50, -1000) is far above it.
    #expect(after(.next, from: centred(on: 140, 100)) == centred(on: 230, 124))
    #expect(after(.next, from: centred(on: 50, -1000)) == centred(on: 230, 124))

    // Cells 4000 wide, pitch 4080: 2000 right of the second panel's corner is in its cell but past the panel, 100
    // wide, whose right edge comes to the centre.
    let uneven = BoardLayout(board: Board.empty.appending(
        Round(id: .generate(), columns: ColumnCount(2)!, panels: [panel(4000, 300), panel(100, 300)])!))
    #expect(after(.next, from: centred(on: 2000, 250), on: uneven) == centred(on: 4180, 250))

    // The narrow panel first: 3900 is in its cell, 4000 wide, but 3800 past the panel and 180 before the second one.
    // Label bands beside a cell that wide are 200 high, so the narrow panel is 100 x 500 with its band.
    let narrowFirst = BoardLayout(board: Board.empty.appending(
        Round(id: .generate(), columns: ColumnCount(2)!, panels: [panel(100, 300), panel(4000, 300)])!))
    #expect(CellGrid(layout: narrowFirst).position(nearest: ScenePoint(x: 3900, y: 250)) == 1)
    #expect(after(.next, from: centred(on: 3900, 250), on: narrowFirst) == centred(on: 3900, 250))
    #expect(after(.previous, from: centred(on: 3900, 250), on: narrowFirst) == centred(on: 50, 250))

    let one = BoardLayout(board: Board.empty.appending(Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel(100, 200)])!))
    #expect(after(.next, from: a, on: one) == a)
    #expect(after(.previous, from: a, on: one) == a)
}

@Test("A step from the edge an earlier step came to keeps that spot at every zoom", arguments: [0.3, 0.7, 1.1, 2.3, 4.9])
func stepsFromAnEdge(scale: Double) {
    // 250 right of D's corner is past C, 100 wide: Previous comes to C's right edge, then to B's.
    let onD = Camera(scale: scale, offset: DevicePoint(x: 400 - 250 * scale, y: 300 - 756 * scale))
    let centre = after(.previous, .previous, from: onD).scenePoint(at: viewport.center, in: viewport)
    #expect(abs(centre.x - 280) < 0.001)
    #expect(abs(centre.y - 100) < 0.001)
}

@Test("Two Next before one frame move two panels")
func stepsBeforeOneFrame() {
    #expect(after(.next, .next, from: centred(on: 230, 100)) == centred(on: 50, 756))
}
