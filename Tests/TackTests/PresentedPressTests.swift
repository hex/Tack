@testable import TackCore
@testable import TackViewer
import Testing

private func drawn(_ sheet: BoardSheet, offset: Double = 0) -> DrawnBoard {
    DrawnBoard(layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: offset, y: 0))),
               viewport: Viewport(size: ViewSize(width: 480, height: 148), backingScale: 1))
}

@Test("A press waits only where a line of Y is not painted yet: at x = 160 and at y = 68 of frame 42, not on the picture beside it")
func presentedInkEdges() {
    let x = MarkSelectionSheet()
    let y = BoardSheet(id: .generate(), name: .initial, rounds: x.sheet.rounds, marks: [x.m])
    let board = drawn(y)
    let left = DevicePixelRect(left: 0, top: 0, right: 160, bottom: 80)
    let right = DevicePixelRect(left: 160, top: 0, right: 180, bottom: 68)
    var ink = PresentedInk()
    func press(_ xPoint: Double, _ yPoint: Double, in frame: DrawnBoard) -> MarkPress {
        MarkPress.resolve(at: ViewPoint(x: xPoint, y: yPoint), in: frame, sheet: y, folder: x.folder, generation: 12, ink: ink)
    }
    let picture = y.rounds[0].panels[0].id
    ink.present(sequence: 42, folder: x.folder, sheet: y.id, generation: 12, board: board, clips: [left])
    ink.present(sequence: 41, folder: x.folder, sheet: x.sheet.id, generation: 11, board: drawn(x.sheet), clips: [right])
    #expect(press(159, 68, in: board) == .mark(x.m.id))
    #expect(press(160, 68, in: board) == .wait)
    #expect(press(160, 40, in: board) == .place(.band(picture)))
    #expect(press(160, 100, in: board) == .place(.image(picture)))
    #expect(press(160, 40, in: drawn(y, offset: 1)) == .wait)
    ink.present(sequence: 43, folder: x.folder, sheet: y.id, generation: 12, board: board, clips: [left, right])
    #expect(press(160, 67, in: board) == .mark(x.m.id))
    #expect(press(160, 68, in: board) == .wait)
    #expect(press(180, 67, in: board) == .wait)
    let moved = drawn(y, offset: 20)
    ink.present(sequence: 44, folder: x.folder, sheet: y.id, generation: 12, board: moved, clips: [])
    #expect(press(10, 40, in: moved) == .place(.ground))
    ink.present(sequence: 45, folder: x.folder, sheet: y.id, generation: 11, board: board, clips: [left, right])
    #expect(press(159, 68, in: board) == .wait)
    #expect(MarkPress.resolve(at: ViewPoint(x: 170, y: 40), in: board, sheet: y.with(marks: []),
                              folder: x.folder, generation: nil, ink: PresentedInk()) == .place(.band(picture)))
}

@Test("The chosen pin beats a higher number, a chip and ink. A gap reaches the direct line or the picture")
func presentedPressOrder() throws {
    let x = MarkSelectionSheet()
    let board = drawn(x.sheet)
    let first = board.layout.placements[0]
    let pins = try [5, 9].map { number in
        try #require(PinBadge(number: Int64(number), at: CommentPixel(x: 159, y: 30), on: first, in: board))
    }
    let chip = RoundID(rawValue: "r-00000000-0000-4000-8000-000000000002")!
    var ink = PresentedInk()
    ink.present(sequence: 42, folder: x.folder, sheet: x.sheet.id, generation: 12, board: board,
                clips: [DevicePixelRect(left: 0, top: 0, right: 480, bottom: 148)])
    func press(_ point: ViewPoint, badges: [PinBadge] = [], round: RoundID? = nil, selected: MarkID? = nil) -> MarkPress {
        MarkPress.resolve(at: point, in: board, sheet: x.sheet, folder: x.folder, generation: 12, ink: ink,
                          pins: badges, chosen: 5, chip: round, selected: selected)
    }
    let point = ViewPoint(x: 170, y: 68)
    #expect(press(point, badges: pins, round: chip) == .comment(5))
    #expect(press(point, round: chip) == .chip(chip))
    #expect(press(point) == .mark(x.m.id))
    #expect(press(ViewPoint(x: 150, y: 68), selected: x.m.id) == .handle(x.m.id, .start))
    #expect(press(ViewPoint(x: 170, y: 80), badges: pins) == .place(.image(first.panel.id)))
    ink.present(sequence: 43, folder: x.folder, sheet: x.sheet.id, generation: 12, board: board,
                clips: [DevicePixelRect(left: 150, top: 0, right: 480, bottom: 148)])
    let beside = ViewPoint(x: 149, y: 68)
    #expect(press(beside, selected: x.m.id) == .handle(x.m.id, .start))
    #expect(press(beside) == .wait)
}

@Test("While the marks of Y are made, as set 12, a press on a picture beside them selects it, and one where a line will be waits, also when a square of X from set 11 comes late. On the screen the line takes it. When the marks cannot be made, or never come to the screen, the picture under the line does")
func pressesWaitOnlyForMarksThatCome() throws {
    let x = MarkSelectionSheet()
    let other = MarkSelectionSheet()
    let y = BoardSheet(id: .generate(), name: SheetName("Y")!, rounds: other.sheet.rounds, marks: [other.m])
    let snapshot = BoardSnapshot(
        folder: try CommentedBoard("A").opened,
        board: Board(revision: Revision(7), sheets: [x.sheet, y], comments: Comments()), folderID: x.folder)
    let board = drawn(y)
    let picture = y.rounds[0].panels[0].id
    var overlay = TestOverlay()
    var ink = PresentedInk()
    func press(_ xPoint: Double, _ yPoint: Double) -> MarkPress {
        MarkPress.resolve(
            at: ViewPoint(x: xPoint, y: yPoint), in: board, sheet: y, folder: x.folder, generation: overlay.expected, ink: ink,
            isInkComing: overlay.isInkComing)
    }
    func plan() -> [MarkTileRequest] {
        _ = overlay.plan(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0)), viewport: board.viewport)
        return overlay.takeRequests(limit: 6)
    }
    /// Has the marks of Y made anew after those of X, and gives the squares asked for.
    func turnToY() throws -> [MarkTileRequest] {
        _ = overlay.accept(x.sheet, of: snapshot, fit: false)
        let late = plan()
        _ = overlay.accept(y, of: snapshot, fit: false)
        let requests = plan()
        for request in late {
            let kept = overlay.prepared(request.key, .success(request.key))
            #expect(!kept)
        }
        try #require(!requests.isEmpty && requests.allSatisfy { $0.key.generation == overlay.expected })
        return requests
    }
    func isWaiting() -> Bool { press(170, 68) == .wait && press(100, 100) == .place(.image(picture)) }

    for _ in 0..<11 { _ = overlay.accept(x.sheet, of: snapshot, fit: false) }
    let made = try turnToY()
    #expect(overlay.expected == 12)
    #expect(isWaiting())
    for request in made { _ = overlay.prepared(request.key, .success(request.key)) }
    #expect(isWaiting())
    let uploading = overlay.upload(while: { _ in true }) { $0 }
    #expect(isWaiting())
    overlay.uploadsCompleted(uploading, failure: nil)
    // Made and never drawn.
    #expect(press(170, 68) == .place(.image(picture)))
    _ = plan()
    ink.present(
        sequence: 1, folder: x.folder, sheet: y.id, generation: overlay.displayed?.number, board: board,
        clips: [DevicePixelRect(left: 0, top: 0, right: 480, bottom: 148)])
    #expect(press(170, 68) == .mark(other.m.id))
    #expect(press(170, 80) == .place(.image(picture)))

    for request in try turnToY() {
        _ = overlay.prepared(request.key, .failure(.markTooLarge(id: other.m.id, field: "from", value: "[1,1]")))
    }
    #expect(press(170, 68) == .place(.image(picture)))
    _ = try turnToY()
    #expect(isWaiting())
}

@Test("Over a line across two pictures the round's chip takes a press first, and then the line, before a label or a picture. It does so up to 3 points beside its ink, of two in reach the one the press is on, and beyond that what is below it is pressed. The marks have no part in what a round of handles beside a selected one takes")
func pressesOverInkAndLabels() throws {
    let x = MarkSelectionSheet()
    let across = Mark(id: .generate(), panel: nil, shape: .line(
        MarkSegment(from: MarkPoint(x: 20, y: 24)!, to: MarkPoint(x: 260, y: 24)!)!, Stroke(width: MarkLength(4)!, color: MarkDefaults.strokeColor)))
    let sheet = x.sheet.with(marks: [across, x.m, x.n])
    let (board, round) = (drawn(sheet), sheet.rounds[0])
    var ink = PresentedInk()
    ink.present(PresentedFrame(
        sequence: 1, folder: x.folder, sheet: sheet.id, marks: Revision(7), generation: 4,
        clips: [DevicePixelRect(left: 0, top: 0, right: 480, bottom: 148)], board: board))
    func press(_ xPoint: Double, _ yPoint: Double, chip: RoundID? = nil, selected: MarkID? = nil) -> MarkPress {
        MarkPress.resolve(
            at: ViewPoint(x: xPoint, y: yPoint), in: board, sheet: sheet, folder: x.folder, generation: 4, ink: ink, isInkComing: false, chip: chip,
            selected: selected)
    }
    #expect(press(40, 24, chip: round.id) == .chip(round.id))
    #expect(press(170, 24) == .mark(across.id))
    #expect(press(240, 28) == .mark(across.id))
    #expect(press(240, 30) == .place(board.place(at: ViewPoint(x: 240, y: 30))))
    #expect(press(170, 68) == .mark(x.m.id))
    #expect(press(170, 72) == .mark(x.n.id))
    #expect(press(170, 80) == .place(.image(round.panels[0].id)))
    #expect(press(255, 24, selected: across.id) == .handle(across.id, .end))
}

@Test("The only note of a sheet of no pictures is not painted while its words are typed again. The sheet keeps the room it has, and is not laid out anew, and the note is painted once that is over")
func aNoteTypedAgainLeavesTheRoom() throws {
    let note = Note(
        at: MarkPoint(x: 0, y: 0)!, text: NoteText("A")!, size: MarkLength(40)!, width: MarkLength(104)!, color: MarkDefaults.noteColor,
        fill: MarkDefaults.noteFill)
    let mark = Mark(id: .generate(), panel: nil, shape: .note(note))
    let sheet = BoardSheet(id: .initial, name: .initial, rounds: [], marks: [mark], minimumSize: SheetSize(width: 200, height: 148)!)
    let snapshot = BoardSnapshot(
        folder: try CommentedBoard("A").opened, board: Board(revision: Revision(7), sheets: [sheet], comments: Comments()),
        folderID: FileID(device: 1, inode: 1))
    var overlay = TestOverlay()
    /// The marks painted in a view of 400 by 300, and the room of the sheet.
    func painted() -> (marks: [MarkID], room: SceneSize?) {
        _ = overlay.plan(
            camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0)),
            viewport: Viewport(size: ViewSize(width: 400, height: 300), backingScale: 1))
        let requests = overlay.takeRequests(limit: 6)
        for request in requests { _ = overlay.prepared(request.key, .success(request.key)) }
        return (requests.first?.marks.map(\.id) ?? [], requests.first?.layout.bounds.size)
    }
    let room = SceneSize(width: 200, height: 148)
    guard case .layOut(let layout, _) = overlay.accept(sheet, of: snapshot, fit: true) else {
        Issue.record("a sheet shown first is not laid out")
        return
    }
    #expect(layout.bounds.size == room && painted() == ([mark.id], room))
    guard case .marksOnly = overlay.accept(sheet, of: snapshot, fit: false, hiding: [mark.id]) else {
        Issue.record("the sheet is laid out anew")
        return
    }
    #expect(painted() == ([], nil))
    guard case .marksOnly = overlay.accept(sheet, of: snapshot, fit: false) else {
        Issue.record("the sheet is laid out anew")
        return
    }
    #expect(painted() == ([mark.id], room))
}
