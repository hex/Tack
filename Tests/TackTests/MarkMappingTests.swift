import TackCore
import TackViewer
import Testing

private let ink = Stroke(width: MarkLength(10)!, color: MarkColor("#ff3b30")!)

private func pixel(_ x: Double, _ y: Double) -> MarkPoint {
    MarkPoint(x: x, y: y)!
}

private struct TwoPictures {
    let round = RoundID.generate()
    let panels = (0..<2).map { _ in
        Panel(
            id: .generate(), label: "A",
            image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
            size: PixelSize(width: 200, height: 100)!)
    }

    func drawn(scale: Double = 2, withoutFirst: Bool = false, covered: Double = 0) -> DrawnBoard {
        let row = Round(id: round, columns: ColumnCount(2)!, panels: withoutFirst ? [panels[1]] : panels)!
        return DrawnBoard(
            layout: BoardLayout(rounds: [row]),
            projection: Projection(camera: Camera(scale: scale, offset: DevicePoint(x: 0.4, y: 0.4))),
            viewport: Viewport(size: ViewSize(width: 1200, height: 800), backingScale: 2, coveredTop: covered, coveredLeft: covered))
    }
}

@Test("The snapped frame picks the second A, clamps to its last edge and leaves the gutter to Background")
func markOnSecondPicture() throws {
    let pair = TwoPictures()
    let board = pair.drawn()
    let second = board.layout.placements[1]
    let start = ViewPoint(x: 290, y: 68)
    let native = try second.nativePoint(for: board.scenePoint(at: start))
    #expect(native == pixel(10, 20))
    #expect(board.viewPoint(of: second.scenePoint(for: native)) == start)
    var arrow = try MarkMapping(at: start, in: board, tool: .arrow, target: .picture)
    try arrow.move(to: ViewPoint(x: 510, y: 68), in: board)
    let mark = try arrow.end(with: ink)
    #expect(mark.panel == pair.panels[1].id)
    #expect(mark.shape == .arrow(MarkSegment(from: pixel(10, 20), to: pixel(200, 20))!, ink))

    let gap = ViewPoint(x: 240, y: 68)
    for point in [gap, ViewPoint(x: 200, y: 68), ViewPoint(x: 290, y: 47)] {
        #expect(throws: MarkRefusal.chooseBackground) {
            try MarkMapping(at: point, in: board, tool: .line, target: .picture)
        }
    }
    var line = try MarkMapping(at: gap, in: board, tool: .line, target: .background)
    try line.move(to: ViewPoint(x: 300, y: 68), in: board)
    let background = try line.end(with: ink)
    #expect(background.panel == nil)
    #expect(background.shape == .line(MarkSegment(from: pixel(240, 68), to: pixel(300, 68))!, ink))
}

@Test("Controls and the far edge are silent, while an empty sheet needs a picture")
func markPressOutsideSheet() {
    let board = TwoPictures().drawn(covered: 20)
    for point in [ViewPoint(x: 19, y: 70), ViewPoint(x: 100, y: 19), ViewPoint(x: 480, y: 70)] {
        #expect(throws: MarkRefusal.outside) {
            try MarkMapping(at: point, in: board, tool: .pen, target: .background)
        }
    }
    let empty = DrawnBoard(layout: BoardLayout(rounds: []), projection: board.projection, viewport: board.viewport)
    #expect(throws: MarkRefusal.emptySheet) {
        try MarkMapping(at: ViewPoint(x: 30, y: 80), in: empty, tool: .pen, target: .picture)
    }
}

@Test("The pen stops at the first crossing and keeps samples from before the drag")
func penLeavesPicture() throws {
    let board = TwoPictures().drawn()
    let start = ViewPoint(x: 10, y: 58)
    var pen = try MarkMapping(at: start, in: board, tool: .pen, target: .picture)
    try pen.move(to: ViewPoint(x: 210, y: 58), in: board)
    try pen.move(to: ViewPoint(x: 20, y: 68), in: board)
    let mark = try pen.end(with: ink)
    #expect(mark.shape == .pen(MarkPath([pixel(10, 10), pixel(200, 10)])!, ink))

    var diagonal = try MarkMapping(at: start, in: board, tool: .pen, target: .picture)
    try diagonal.move(to: ViewPoint(x: 12, y: 60), in: board)
    #expect(throws: MarkRefusal.notDragged) { try diagonal.end(with: ink) }
    try diagonal.move(to: ViewPoint(x: 212, y: 160), in: board)
    #expect(diagonal.points == [pixel(10, 10), pixel(12, 12), pixel(188, 100)])
}

@Test("A pen path has the place the pointer rests at once, at the press, on its way and where the button comes up")
func penRests() throws {
    let board = TwoPictures().drawn()
    let (start, end) = (ViewPoint(x: 10, y: 58), ViewPoint(x: 30, y: 58))
    var pen = try MarkMapping(at: start, in: board, tool: .pen, target: .picture)
    for point in [start, end, end, start, start] { try pen.move(to: point, in: board) }
    #expect(pen.points == [pixel(10, 10), pixel(30, 10), pixel(10, 10)])
}

@Test("The corners stay in drag order and a flat box is refused even after a drag back")
func markBoxBackwards() throws {
    let board = TwoPictures().drawn()
    var box = try MarkMapping(at: ViewPoint(x: 40, y: 78), in: board, tool: .rectangle, target: .picture)
    try box.move(to: ViewPoint(x: 10, y: 53), in: board)
    let mark = try box.end(with: ink)
    #expect(mark.shape == .rect(MarkBox(from: pixel(40, 30), to: pixel(10, 5))!, ink))
    try box.move(to: ViewPoint(x: 39, y: 78), in: board)
    #expect(throws: MarkRefusal.flatBox) { try box.end(with: ink) }
}

@Test("Zoom moves the tip under a resting pointer without changing the start or the drag threshold")
func markAcrossZoom() throws {
    let pair = TwoPictures()
    let board = pair.drawn()
    var line = try MarkMapping(at: ViewPoint(x: 40, y: 110), in: board, tool: .dashed, target: .picture)
    let pointer = ViewPoint(x: 43, y: 113)
    try line.move(to: pointer, in: board)
    #expect(line.isDrag)
    try line.move(to: pointer, in: pair.drawn(scale: 4))
    let mark = try line.end(with: ink)
    #expect(mark.shape == .dashed(MarkSegment(from: pixel(40, 62), to: pixel(21.5, 8.5))!, ink))
}

@Test("Taking out the first A stops the stroke on the second even if the old frame comes back")
func movedMarkTarget() throws {
    let pair = TwoPictures()
    let board = pair.drawn()
    var pen = try MarkMapping(at: ViewPoint(x: 290, y: 68), in: board, tool: .pen, target: .picture)
    try pen.move(to: ViewPoint(x: 299, y: 72), in: board)
    let next = ViewPoint(x: 310, y: 78)
    let changed = pair.drawn(withoutFirst: true)
    #expect(throws: MarkRefusal.changed) { try pen.move(to: next, in: changed) }
    #expect(throws: MarkRefusal.changed) { try pen.move(to: next, in: board) }
    #expect(throws: MarkRefusal.changed) { try pen.end(with: ink) }
    #expect(pen.panel == pair.panels[1].id)
    #expect(pen.points == [pixel(10, 20), pixel(19, 24)])
}
