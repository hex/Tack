import TackCore
import TackViewer
import Testing

private let layout: BoardLayout = {
    let panels = (0..<2).map { _ in
        Panel(id: .generate(), label: "A",
              image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
              size: PixelSize(width: 200, height: 100)!)
    }
    return BoardLayout(rounds: [Round(id: .generate(), columns: ColumnCount(2)!, panels: panels)!])
}()
private let red = Stroke(width: MarkLength(4)!, color: MarkColor("#ff0000")!)
private let id = MarkID(rawValue: "m-00000000-0000-4000-8000-000000000001")!

private func edit(_ shape: MarkShape, picture: Int = 0) throws -> MarkReshape {
    try MarkReshape(Mark(id: id, panel: layout.placements[picture].panel.id, shape: shape), in: layout)
}

private func p(_ x: Double, _ y: Double) -> MarkPoint { MarkPoint(x: x, y: y)! }
private func scene(_ x: Double, _ y: Double) -> ScenePoint { ScenePoint(x: x, y: y) }

@Test("A grabbed arrow slides along either edge, an end taken beside its middle does not jump, and coming back does nothing")
func arrowSlidesAtEdges() throws {
    let arrow = try edit(.arrow(MarkSegment(from: p(10, 20), to: p(60, 20))!, red))
    let start = scene(30, 68)
    let top = try arrow.drag(from: start, to: scene(30, -2))
    #expect(top == .arrow(MarkSegment(from: p(10, 0), to: p(60, 0))!, red))
    let right = try arrow.drag(from: start, to: scene(300, 88))
    #expect(right == .arrow(MarkSegment(from: p(150, 40), to: p(200, 40))!, red))
    let held = try arrow.drag(from: scene(12, 69), to: scene(22, 79), handle: .start)
    #expect(held == .arrow(MarkSegment(from: p(20, 30), to: p(60, 20))!, red))
    let back = try arrow.drag(from: start, to: start)
    #expect(back == nil)
    #expect(throws: MarkReshape.Failure.invalid(.sameEnds)) {
        try arrow.drag(from: scene(10, 68), to: scene(60, 68), handle: .start)
    }
}

@Test("A corner can cross its opposite. At six view points a tie takes the later handle")
func crossingMarkCorner() throws {
    let box = try edit(.rect(MarkBox(from: p(10, 20), to: p(16, 50))!, red))
    let board = DrawnBoard(layout: layout, projection: Projection(camera: Camera(scale: 4, offset: DevicePoint(x: 0, y: 0))),
                           viewport: Viewport(size: ViewSize(width: 800, height: 400), backingScale: 2))
    #expect(box.handle(at: ViewPoint(x: 26, y: 136), in: board) == .topRight)
    #expect(box.handle(at: ViewPoint(x: 26, y: 135), in: board) == nil)
    let changed = try box.drag(from: scene(10, 68), to: scene(80, 118), handle: .topLeft)
    #expect(changed == .rect(MarkBox(from: p(80, 70), to: p(16, 50))!, red))
    #expect(throws: MarkReshape.Failure.invalid(.flatBox)) {
        try box.drag(from: scene(10, 68), to: scene(16, 88), handle: .topLeft)
    }
}

@Test("One pen vertex moves without a round trip through sheet coordinates for the others")
func reshapePenVertex() throws {
    let path = MarkPath([p(0.1, 0.7), p(10, 20), p(30.7, 0.1)])!
    let pen = try edit(.pen(path, red), picture: 1)
    #expect(pen.handles(near: scene(291, 68)).map(\.kind) == [.point(2)])
    #expect(pen.handles(near: scene(291, 68), penPoint: 3).map(\.kind) == [.point(3)])
    let result = try pen.drag(from: scene(290, 68), to: scene(500, 60), handle: .point(2))
    let shape = try #require(result)
    guard case .pen(let moved, _) = shape else {
        Issue.record("Lost the pen")
        return
    }
    #expect(moved.points[1] == p(200, 12))
    for i in [0, 2] {
        #expect(moved.points[i].x.bitPattern == path.points[i].x.bitPattern)
        #expect(moved.points[i].y.bitPattern == path.points[i].y.bitPattern)
    }
}

private func note(_ x: Double) -> Note {
    Note(at: p(x, 4), text: NoteText("AA")!, size: MarkLength(40)!, width: MarkLength(128)!,
         color: red.color, fill: MarkColor("#ffe27a")!)
}

@Test("A narrower note wraps below the picture without moving or shrinking its type")
func noteWidthRefusal() throws {
    let original = note(10)
    let form = try edit(.note(original))
    #expect(form.handles().first?.point == scene(138, 100))
    // At width 40 the column is 20. Two lines take 20 + 2 × 56 = 132.
    #expect(throws: MarkReshape.Failure.noteDoesNotFit) {
        try form.drag(from: scene(138, 100), to: scene(50, 100), handle: .width)
    }
    #expect(form.mark.shape == .note(original))
}

@Test("Three right presses give one replacement and the whole note stops at the edge")
func repeatedNoteNudge() throws {
    let form = try edit(.note(note(10)))
    let result = try form.nudge(.right, count: 3)
    #expect(result == .note(note(13)))
    let stopped = try form.nudge(.right, count: 100)
    #expect(stopped == .note(note(72)))
    let edge = try edit(.note(note(72)))
    let unchanged = try edge.nudge(.right)
    #expect(unchanged == nil)
}

@Test("Retargeting keeps the sheet position and exposes both overflowing fields for correction")
func retargetMarkFields() throws {
    let line = try edit(.line(MarkSegment(from: p(10, 20), to: p(30, 20))!, red), picture: 1)
    let background = try line.retarget(to: nil)
    #expect(background.mark.shape == .line(MarkSegment(from: p(290, 68), to: p(310, 68))!, red))
    #expect(background.invalidFields.isEmpty)
    let first = try background.retarget(to: layout.placements[0].panel.id)
    #expect(first.mark.id == id)
    #expect(first.mark.shape == .line(MarkSegment(from: p(290, 20), to: p(310, 20))!, red))
    #expect(first.invalidFields == [.startX, .endX])
    let inside = try first.nudge(.left)
    #expect(inside == .line(MarkSegment(from: p(180, 20), to: p(200, 20))!, red))
    let wide = try edit(.line(MarkSegment(from: p(-1, 20), to: p(200, 20))!, red))
    #expect(throws: MarkReshape.Failure.tooLarge) { try wide.nudge(.right) }
}
