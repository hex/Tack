import TackCore
import TackViewer
import Testing

/// The view is 800 x 600 points at 1 device pixel per point, so its centre is device point (400, 300).
/// A camera at scale 1 with offset (400 - x, 300 - y) puts scene point (x, y) at the centre.
private let plain = Viewport(size: ViewSize(width: 800, height: 600), backingScale: 1)
private let cells = CellGrid(layout: BoardLayout(board: SmallBoard().board))

private func centred(on x: Double, _ y: Double) -> Camera {
    Camera(scale: 1, offset: DevicePoint(x: 400 - x, y: 300 - y))
}

private func flip(_ direction: FlipDirection, from x: Double, _ y: Double) -> DevicePoint? {
    centred(on: x, y).flipped(direction, cells: cells, in: plain)?.offset
}

@Test("A flip within a round moves one cell pitch and keeps the same spot of the neighbour under the centre")
func flipWithinARound() {
    // A0 to A1: 180 px right, so the board moves 180 px left.
    #expect(flip(.right, from: 50, 100) == DevicePoint(x: 170, y: 200))
    // A1 to A0, and A0 to A3 below it in the same round.
    #expect(flip(.left, from: 230, 100) == DevicePoint(x: 350, y: 200))
    #expect(flip(.down, from: 50, 100) == DevicePoint(x: 350, y: -128))
    // Up within the round: A3 at (0, 328) to A0 at (0, 0), and A4 at (180, 328) to A1 at (180, 0).
    #expect(flip(.up, from: 50, 428) == DevicePoint(x: 350, y: 200))
    #expect(flip(.up, from: 230, 428) == DevicePoint(x: 170, y: 200))
    let after = centred(on: 50, 100).flipped(.right, cells: cells, in: plain)!
    #expect(after.scenePoint(at: plain.center, in: plain) == ScenePoint(x: 230, y: 100))

    // At 0.5 device pixels per image pixel on a 2x screen, the same flip moves 180 x 0.5 = 90 device pixels.
    let retina = Viewport(size: ViewSize(width: 800, height: 600), backingScale: 2)
    // Centre device point (800, 600) shows scene point (50, 100) at scale 0.5: offset (775, 550).
    let halfSize = Camera(scale: 0.5, offset: DevicePoint(x: 775, y: 550))
    #expect(halfSize.flipped(.right, cells: cells, in: retina)?.offset == DevicePoint(x: 685, y: 550))
}

@Test("Down from a column the partial last row lacks lands on that row's last panel")
func flipIntoAPartialRow() {
    // A2 at (360, 0) down: row 1 has no column 2, so A4 at (180, 328); the board moves by (180, -328).
    #expect(flip(.down, from: 410, 100) == DevicePoint(x: 170, y: -128))
}

@Test("Flips across rounds with different pitches move by the difference of the cell origins")
func flipAcrossRounds() {
    // A4 at (180, 328) down to B1 at (380, 656): moves (200, 328).
    #expect(flip(.down, from: 230, 428) == DevicePoint(x: -30, y: -456))
    // B0 at (0, 656) up to A3 at (0, 328), the last row of round A.
    #expect(flip(.up, from: 50, 700) == DevicePoint(x: 350, y: -72))
    // B1 at (380, 656) up to A4 at (180, 328), the same column of round A's last row.
    #expect(flip(.up, from: 430, 700) == DevicePoint(x: 170, y: -72))
}

@Test("A flip off the board's edge moves nothing")
func flipAtTheBoardEdge() {
    #expect(flip(.left, from: 50, 100) == nil)
    #expect(flip(.up, from: 50, 100) == nil)
    #expect(flip(.right, from: 410, 100) == nil)
    // A4 is the last panel of a partial row: nothing to its right.
    #expect(flip(.right, from: 230, 428) == nil)
    #expect(flip(.down, from: 50, 700) == nil)
    #expect(flip(.right, from: 430, 700) == nil)
    // An empty board has no cells.
    let empty = CellGrid(layout: BoardLayout(board: .empty))
    #expect(centred(on: 0, 0).flipped(.right, cells: empty, in: plain) == nil)
}

@Test("With the centre in a gap the nearest cell is current; a tie goes to the cell first in board order")
func flipFromAGap() {
    // x 150 is 50 from A0 (ends at 100) and 30 from A1 (starts at 180): A1 is current, so right goes to A2.
    #expect(flip(.right, from: 150, 100) == DevicePoint(x: 70, y: 200))
    // x 340 in round B is 40 from both B0 (ends at 300) and B1 (starts at 380): B0 comes first, so up goes
    // to A3 at (0, 328), a move of (0, -328). Up from B1 would go to A4 at (180, 328), a move of (-200, -328).
    #expect(flip(.up, from: 340, 700) == DevicePoint(x: 60, y: -72))
    // y 290 is 42 below A0 (ends at 248) and 38 above A3 (starts at 328): A3 is current, so right goes to A4.
    #expect(flip(.right, from: 50, 290) == DevicePoint(x: 170, y: 10))
}
