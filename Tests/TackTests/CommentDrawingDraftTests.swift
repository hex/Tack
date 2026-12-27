@testable import TackCore
@testable import TackViewer
import Testing

let commentArrow = CommentDrawing.arrow(
    MarkSegment(from: MarkPoint(x: 10, y: 20)!, to: MarkPoint(x: 40, y: 60)!)!,
    Stroke(width: MarkLength(10)!, color: MarkColor("#ff3b30")!))
let commentBox = CommentDrawing.rect(
    MarkBox(from: MarkPoint(x: 20, y: 30)!, to: MarkPoint(x: 80, y: 90)!)!,
    Stroke(width: MarkLength(3)!, color: MarkColor("#abcdef")!))

@Test("Escape consumes release at 31. Shape 32 can be edited and removed while 33 is refused")
func commentDrawingLimit() throws {
    let b = try CommentedBoard("AB")
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(b.url.filePath)))
    let sheet = try #require(status.shownSheet)
    let board = DrawnBoard(layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
                           viewport: Viewport(size: ViewSize(width: 800, height: 600), backingScale: 1))
    var editing = BoardEditing()
    editing.begin(commentOn: try b.picture("A"), in: status)
    editing.setDrawings(Array(repeating: commentArrow, count: 31))
    let draft = try #require(editing.comment)
    var ink = CommentDrawingDraft(draft)
    let start = ViewPoint(x: 20, y: 78), end = ViewPoint(x: 80, y: 138)
    let other = board.layout.placements[1].imageFrame
    #expect(throws: MarkFormError.self) {
        try ink.press(.box, at: ViewPoint(x: other.minX + 1, y: other.minY + 1), in: board)
    }
    try ink.press(.box, at: start, in: board)
    ink.cancelPress()
    #expect(ink.isCapturing)
    try ink.release(at: end, in: board)
    #expect(!ink.isCapturing && ink.drawings.count == 31)
    try ink.press(.box, at: start, in: board)
    try ink.release(at: end, in: board)
    #expect(ink.drawings.count == 32 && !ink.canAdd)
    #expect(throws: MarkFormError.self) { try ink.press(.arrow, at: start, in: board) }
    var form = try ink.form(at: 31)
    #expect(form.text(for: .width) == "10" && form.text(for: .colour) == "#ff3b30")
    form.setText("3", for: .width)
    form.setText("#abcdef", for: .colour)
    try ink.apply(form, replacing: 31)
    #expect(ink.drawings.last == commentBox)
    #expect(ink.accessibilityLabel(at: 31) == "Box 32 of 32, A, (20, 30) to (80, 90)")
    ink.remove(at: 31)
    #expect(ink.drawings.count == 31 && ink.canAdd)
    let over = editing.setDrawings(Array(repeating: commentBox, count: 33))
    #expect(!over && editing.comment?.needsWords == true)
    #expect(editing.comment?.wordsPrompt == "Type a comment or press Escape to discard the drawings.")
    let blank = editing.commit()
    #expect(blank == .refused(.commentBlank) && editing.comment?.drawings.count == 31)
    editing.setDrawings([])
    let empty = editing.commit()
    #expect(empty == .nothing && editing.comment == nil)
}

@Test("A live drawing follows its picture from (280,48) to (0,48) and disappears with the picture")
func commentDrawingPlacement() throws {
    let b = try CommentedBoard("AB")
    let sheet = try b.onDisk.sheets[0]
    let round = sheet.rounds[0]
    let id = try b.picture("B")
    let review = CommentReview("Here", on: id, seen: try b.shown("B"), drawings: [commentArrow, commentBox], next: 5)
    func projected(_ panels: [Panel], hidden: Bool = false, covered: Bool = false) -> CommentProjection? {
        let row = Round(id: round.id, columns: ColumnCount(2)!, panels: panels)!
        return CommentProjection(review, in: BoardLayout(rounds: [row]), hidesPins: hidden, allSheets: covered)
    }
    let first = try #require(projected(round.panels))
    #expect(first.clip == SceneRect(x: 280, y: 48, width: 200, height: 100))
    #expect(first.marks.map(\.panel) == [id, id])
    let placed = try MarkReshape(first.marks[0], in: BoardLayout(rounds: [
        Round(id: round.id, columns: ColumnCount(2)!, panels: round.panels)!]))
    #expect(placed.handles().map(\.point) == [ScenePoint(x: 290, y: 68), ScenePoint(x: 320, y: 108)])
    let moved = try #require(projected([round.panels[1]]))
    #expect(moved.clip.minX == 0 && moved.clip.minY == 48)
    let replacement = Panel(id: id, label: "B", image: round.panels[0].image, size: round.panels[1].size)
    #expect(projected([replacement]) == nil)
    #expect(projected([round.panels[0]]) == nil)
    #expect(projected(round.panels, hidden: true) == nil && projected(round.panels, covered: true) == nil)
}

@Test("Escape gives up the shape under the pointer, then the numbers typed, and ends drawing only between shapes. The words and the pin stay as they were. A press beside numbers typed has their shape on the picture first, and one they are wrong for waits until they are corrected")
func escapeWhileDrawingOnAComment() throws {
    let b = try CommentedBoard("AB")
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(b.url.filePath)))
    let layout = try BoardLayout(#require(status.shownSheet))
    let board = DrawnBoard(
        layout: layout, projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
        viewport: Viewport(size: ViewSize(width: 800, height: 600), backingScale: 1))
    var editing = BoardEditing()
    editing.begin(commentOn: try b.picture("A"), in: status)
    editing.type("Half")
    editing.place(PinEntry(CommentPixel(x: 7, y: 9)))
    editing.draw(.adding(.arrow))
    editing.aim()
    #expect(editing.isDrawing && !editing.isAiming)
    var session = try #require(editing.comment.flatMap(CommentDrawingSession.init))
    #expect(session.ink.title == "Drawing on new comment")
    let start = ViewPoint(x: 10, y: 68), end = ViewPoint(x: 40, y: 108)

    try session.press(at: start, in: board)
    try session.move(to: end, in: board)
    #expect(session.shapes == [commentArrow] && session.ink.drawings.isEmpty)
    let first = session.giveUp()
    try session.release(at: end, in: board)
    #expect(!first && session.shapes.isEmpty)

    try session.type()
    let fields = [MarkField.startX, .startY, .endX, .endY, .width, .colour]
    #expect(session.typed.map { typed in fields.map { typed.form.text(for: $0) } } == ["", "", "", "", "10", "#ff3b30"])
    for (field, text) in zip(fields, ["10", "20", "201", "60"]) { session.setText(text, for: field) }
    let wrong = MarkFormError(field: .endX, message: "End X must be from 0 to 200.")
    #expect(throws: wrong) { try session.press(at: start, in: board) }
    #expect(session.typed != nil && !session.ink.isCapturing && session.shapes.isEmpty)
    session.setText("40", for: .endX)
    #expect(session.shapes == [commentArrow] && session.ink.drawings.isEmpty)
    try session.press(at: start, in: board)
    try session.release(at: end, in: board)
    #expect(session.typed == nil && session.ink.drawings == [commentArrow, commentArrow])
    // It shows also with the pins away.
    #expect(CommentProjection(session, in: layout)?.marks.count == 2)
    #expect(CommentProjection(session, in: layout)?.clip == SceneRect(x: 0, y: 48, width: 200, height: 100))

    try session.type()
    let (second, third) = (session.giveUp(), session.giveUp())
    #expect(!second && third)
    editing.setDrawings(session.ink.drawings)
    editing.endDrawing()
    let draft = try #require(editing.comment)
    #expect(draft.text == "Half" && draft.pin == PinEntry(CommentPixel(x: 7, y: 9)) && draft.drawings.count == 2)

    // Something the window goes on to takes the shapes as they are, and brings the words back when these are refused.
    editing.type(" ")
    editing.draw(.adding(.box))
    let blank = editing.commit()
    #expect(blank == .refused(.commentBlank) && !editing.isDrawing && editing.comment?.drawings.count == 2)
    editing.draw(.changing(0))
    var correcting = try #require(editing.comment.flatMap(CommentDrawingSession.init))
    try correcting.press(at: start, in: board)
    let isDone = correcting.giveUp()
    #expect(isDone && correcting.ink.drawings == [commentArrow, commentArrow])
}
