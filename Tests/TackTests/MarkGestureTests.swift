import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

private final class GestureBoard {
    let root: TemporaryFolder
    let folder: BoardFolder
    let id: FileID
    let sheet: BoardSheet

    init() throws {
        let root = try TemporaryFolder()
        self.root = root
        for name in ["a.png", "b.png"] { try writeImage(root.path(name), width: 200, height: 100) }
        try #require(try tack("new", "b.tack", in: root).status == 0)
        try #require(try tack("add", "b.tack", "-c", "2", "a.png", "b.png", in: root).status == 0)
        let seen = try readSnapshot(root.path("b.tack"))
        folder = seen.folder
        id = seen.folderID
        sheet = seen.board.sheets[0]
    }

    func put(_ current: BoardSheet, at revision: UInt64) throws {
        let board = Board(revision: Revision(revision), sheets: [current], comments: Comments())
        try BoardFile.encode(board).write(to: URL(filePath: folder.boardFile), options: .atomic)
    }
}

@Test("Three right presses from 10 preview 11, 12, 13. Focus loss spends nothing. One write at 8 and one Undo at 9")
func markNudgePublication() throws {
    let b = try GestureBoard()
    let panel = b.sheet.rounds[0].panels[0].id
    let id = MarkID.generate()
    func note(_ x: Double) -> Mark {
        let words = Note(at: MarkPoint(x: x, y: 4)!, text: NoteText("A")!, size: MarkLength(40)!, width: MarkLength(104)!,
                         color: MarkColor("#1a1a1a")!, fill: MarkColor("#ffe27a")!)
        return Mark(id: id, panel: panel, shape: .note(words))
    }
    let sheet = b.sheet.with(marks: [note(10)])
    try b.put(sheet, at: 7)
    var gesture = try MarkGesture(note(10), on: sheet, in: b.id, input: .key(.right))
    for x in [11.0, 12, 13] {
        try gesture.nudge()
        #expect(gesture.preview == note(x))
    }
    var interrupted = gesture
    interrupted.cancel()
    #expect(interrupted.isCapturing && interrupted.preview == nil)
    let cancelled = interrupted.release()
    #expect(cancelled == nil && !interrupted.isCapturing)
    let before = try readSnapshot(b.folder.path)
    #expect(before.board.revision == Revision(7) && before.board.sheets[0].marks == [note(10)])
    let released = gesture.release()
    let request = try #require(released)
    let repeated = gesture.release()
    #expect(repeated == nil)
    var status = BoardStatus()
    var editing = BoardEditing()
    _ = status.apply(.success(before))
    editing.read(status)
    func perform(_ commit: BoardEditing.Commit) throws {
        guard case .write(let edit) = commit else {
            Issue.record("Expected one mark write")
            return
        }
        let done = EditWrite(edit, on: URL(filePath: b.folder.path), in: WindowID()).perform()
        _ = try done.outcome.get()
        editing.ended(done.edit, done.outcome, in: status)
        _ = status.apply(.success(try readSnapshot(b.folder.path)))
        editing.read(status)
    }
    try perform(editing.mark(request, in: b.id))
    #expect(status.board?.revision == Revision(8) && status.shownSheet?.marks == [note(13)])
    try perform(editing.step(.undo, in: status))
    #expect(status.board?.revision == Revision(9) && status.shownSheet?.marks == [note(10)])
    #expect(editing.history.next(.undo) == nil)
}

@Test("A bad last handle position or a vanished mark discards an earlier valid preview")
func markDragRefusal() throws {
    let x = MarkSelectionSheet()
    let start = ScenePoint(x: 150, y: 68)
    var drag = try MarkGesture(x.m, on: x.sheet, in: x.folder, input: .drag(start, handle: .start))
    try drag.drag(to: ScenePoint(x: 160, y: 68))
    #expect(drag.preview != nil)
    var stale = drag
    stale.read(x.sheet.with(marks: [x.n]), in: x.folder)
    let dropped = stale.release()
    #expect(dropped == nil)
    #expect(throws: MarkReshape.Failure.invalid(.sameEnds)) {
        try drag.drag(to: ScenePoint(x: 190, y: 68))
    }
    let invalid = drag.release()
    #expect(invalid == nil)
}

@Test("Reflow refuses the old conversion at 8. The fresh line begins at (10,68) and history follows its picture")
func retargetAfterReflow() throws {
    let b = try GestureBoard()
    let round = b.sheet.rounds[0]
    let panel = round.panels[1].id
    let segment = MarkSegment(from: MarkPoint(x: 10, y: 20)!, to: MarkPoint(x: 30, y: 20)!)!
    let mark = Mark(id: .generate(), panel: panel, shape: .line(segment, Stroke(width: MarkLength(4)!, color: MarkColor("#ff0000")!)))
    let sheet = b.sheet.with(marks: [mark])
    try b.put(sheet, at: 7)
    func conversion(_ current: BoardSheet, x: Double) throws -> MarkChange {
        let moved = try MarkReshape(mark, in: BoardLayout(current)).retarget(to: nil).mark
        let expected = MarkSegment(from: MarkPoint(x: x, y: 68)!, to: MarkPoint(x: x + 20, y: 68)!)!
        #expect(moved.shape == .line(expected, Stroke(width: MarkLength(4)!, color: MarkColor("#ff0000")!)))
        return try #require(MarkChange(retargeting: mark, to: moved, on: current))
    }
    let old = try conversion(sheet, x: 290)
    let swapped = Round(id: round.id, columns: round.columns, panels: Array(round.panels.reversed()))!
    let next = sheet.with(rounds: [swapped])
    try b.put(next, at: 8)
    let bytes = try Data(contentsOf: URL(filePath: b.folder.boardFile))
    let current = try b.folder.read()
    #expect(throws: TackError.picturesChanged(place: current.place(of: next, at: b.folder.path))) {
        try b.folder.makeMark(old, in: b.id, isHistory: false) { _ in Issue.record("Stale conversion landed") }
    }
    #expect(try Data(contentsOf: URL(filePath: b.folder.boardFile)) == bytes)
    let fresh = try conversion(next, x: 10)
    var made: MarkChange?
    let written = try b.folder.makeMark(fresh, in: b.id, isHistory: false) { made = $0 }
    #expect(written.revision == Revision(9) && fresh.isMade(on: written))
    let background = try #require(written.sheets[0].marks.first)
    let back = try #require(MarkChange(retargeting: background, to: mark, on: written.sheets[0]))
    try b.put(written.sheets[0].with(rounds: [round]), at: 10)
    let reflowed = try b.folder.read()
    #expect(back.made(on: reflowed) == nil)
    let undo = try #require(made).reversed
    let restored = try b.folder.makeMark(undo, in: b.id, isHistory: true) { _ in }
    #expect(restored.revision == Revision(11) && restored.sheets[0].marks == [mark])
}

@Test("A wider picture leaves its row: the bands there are lower and A's image stays at (0,288). An arrow key held, a pin pressed and a line under way on A go on")
func otherBandAboveTheSameImage() throws {
    func picture(_ digit: String, width: Int) -> Panel {
        let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: digit, count: 64))!, fileExtension: "png")!
        return Panel(id: .generate(), label: nil, image: image, size: PixelSize(width: width, height: 100)!)
    }
    let (d, a, b) = (picture("d", width: 200), picture("a", width: 200), picture("b", width: 720))
    let line = exportLine(on: a.id, from: 10, to: 30, y: 20, color: "#ff0000", width: 2)
    let (upper, lower, id) = (RoundID.generate(), RoundID.generate(), SheetID.generate())
    func sheet(_ above: [Panel], _ below: [Panel]) -> BoardSheet {
        BoardSheet(id: id, name: SheetName("X")!, rounds: [
            Round(id: upper, columns: ColumnCount(2)!, panels: above)!, Round(id: lower, columns: ColumnCount(2)!, panels: below)!,
        ], marks: [line])
    }
    // 48 + 100 + 80 + 60 = 288 with B below, whose twelfth is 60, and 60 + 100 + 80 + 48 = 288 with B above.
    let (before, after) = (sheet([d], [a, b]), sheet([d, b], [a]))
    #expect(BoardLayout(before).placements[1].labelFrame.minY == 228 && BoardLayout(after).placements[2].labelFrame.minY == 240)
    #expect(BoardLayout(before).placements[1].imageFrame == BoardLayout(after).placements[2].imageFrame)
    func drawn(_ sheet: BoardSheet) -> DrawnBoard {
        DrawnBoard(layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
                   viewport: Viewport(size: ViewSize(width: 1000, height: 800), backingScale: 1))
    }
    let folder = MarkSelectionSheet().folder

    var gesture = try MarkGesture(line, on: before, in: folder, input: .key(.right))
    try gesture.nudge()
    gesture.read(after, in: folder)
    let moved = gesture.release()
    #expect(moved?.to?.shape == exportLine(on: a.id, from: 11, to: 31, y: 20, color: "#ff0000", width: 2).shape)

    var aim = PinAim(panel: a.id)
    let point = ViewPoint(x: 50, y: 320)
    let miss = aim.press(at: point, in: drawn(before))
    let pick = aim.release(at: point, in: drawn(after))
    #expect(miss == nil && pick?.pixel == CommentPixel(x: 50, y: 32))

    var stroke = try MarkMapping(at: point, in: drawn(before), tool: .line, target: .picture)
    try stroke.move(to: ViewPoint(x: 80, y: 320), in: drawn(after))
    let drawnLine = try stroke.end(with: Stroke(width: MarkLength(2)!, color: MarkColor("#ff0000")!))
    #expect(drawnLine.shape == exportLine(on: a.id, from: 50, to: 80, y: 32, color: "#ff0000", width: 2).shape)
}

@Test("Pressed on an arrow and moved 3 points, it stays, and a double-click has it edited. Moved 4 points it goes along, with the board as that is scrolled too, and is changed once as the button comes up. Escape has it where it was for good, and so does another program that changes it: the person is told why, as they are when an arrow key held moves it, or a line wider than its picture")
func arrowInTheHand() throws {
    let b = try GestureBoard()
    let panel = b.sheet.rounds[0].panels[0].id
    func arrow(_ x: Double, width: Double = 4, as id: MarkID) -> Mark {
        let line = MarkSegment(from: MarkPoint(x: x, y: 20)!, to: MarkPoint(x: x + 50, y: 20)!)!
        return Mark(id: id, panel: panel, shape: .arrow(line, Stroke(width: MarkLength(width)!, color: MarkDefaults.strokeColor)))
    }
    let id = MarkID.generate(), mark = arrow(10, as: id), sheet = b.sheet.with(marks: [mark])
    func drawn(by offset: Double = 0) -> DrawnBoard {
        DrawnBoard(
            layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: offset, y: 0))),
            viewport: Viewport(size: ViewSize(width: 600, height: 400), backingScale: 1))
    }
    var held = HeldMark()
    /// Presses the arrow, drags it to `x`, and does `change` before the button comes up there.
    func drag(to x: Double, clicks: Int = 1, _ change: (inout HeldMark) -> Void = { _ in }) -> (shown: Mark?, outcome: HeldMark.Outcome) {
        held.press(on: id, handle: nil, at: ViewPoint(x: 30, y: 68), in: drawn(), clicks: clicks)
        held.drag(to: ViewPoint(x: x, y: 68), in: drawn(), on: sheet, in: b.id)
        change(&held)
        let shown = held.preview
        let outcome = held.release(at: ViewPoint(x: x, y: 68), in: drawn(), on: sheet, in: b.id)
        return (shown, outcome)
    }
    #expect(drag(to: 33) == (nil, .nothing))
    #expect(drag(to: 33, clicks: 2) == (nil, .edit(id)))
    let change = try #require(MarkChange(from: mark, to: arrow(14, as: id), on: sheet))
    #expect(drag(to: 34) == (arrow(14, as: id), .change(change)))
    #expect(!held.isPressing && held.preview == nil)
    #expect(drag(to: 34) { $0.follow(drawn(by: -6)) }.shown == arrow(20, as: id))
    #expect(drag(to: 34) { $0.cancel() } == (nil, .nothing))
    let changed = drag(to: 34) { $0.read(sheet.with(marks: [arrow(10, width: 9, as: id)]), in: b.id) }
    #expect(changed == (nil, .refused("The picture or mark changed. Review it again.")))

    /// Holds the right arrow key for two presses, and has `next` in place of `first` on the sheet before the second one.
    func hold(_ first: Mark, then next: Mark) -> HeldMark.Outcome {
        held.nudge(id, .right, on: sheet.with(marks: [first]), in: b.id)
        held.read(sheet.with(marks: [next]), in: b.id)
        held.nudge(id, .right, on: sheet.with(marks: [next]), in: b.id)
        return held.endNudge()
    }
    let nudged = try #require(MarkChange(from: mark, to: arrow(12, as: id), on: sheet))
    #expect(hold(mark, then: mark) == .change(nudged))
    #expect(hold(mark, then: arrow(10, width: 9, as: id)) == .refused("The picture or mark changed. Review it again."))
    let wide = Mark(id: id, panel: panel, shape: .line(
        MarkSegment(from: MarkPoint(x: -1, y: 20)!, to: MarkPoint(x: 200, y: 20)!)!, Stroke(width: MarkLength(4)!, color: MarkDefaults.strokeColor)))
    #expect(hold(wide, then: wide) == .refused("The mark is larger than its target. Resize it or choose another target."))
    #expect(!held.isNudging && held.preview == nil)
}
