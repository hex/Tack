import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// What a window does with its drawing tool, on a board of two sheets, X and Y, that hold the same image as often as asked, each 200 by
/// 100 and labelled in order from A. The view shows a sheet at 100% with its top left corner in the view's.
private final class DrawingWindow {
    let root: TemporaryFolder
    let folder: BoardFolder
    let id: FileID
    var status = BoardStatus()
    var editing = BoardEditing()
    var selection = BoardSelection()
    var drawing = StrokeDrawing()
    private var frames = 0

    init(pictures: Int = 1) throws {
        let root = try TemporaryFolder()
        self.root = root
        try writeImage(root.path("a.png"), width: 200, height: 100)
        try #require(try tack("new", "b.tack", in: root).status == 0)
        try #require(try tack("add", "b.tack", "a.png", in: root).status == 0)
        let seen = try readSnapshot(root.path("b.tack"))
        (folder, id) = (seen.folder, seen.folderID)
        let image = seen.board.sheets[0].rounds[0].panels[0]
        let sheets = ["X", "Y"].map { name in
            let panels = "ABC".prefix(pictures).map { Panel(id: .generate(), label: String($0), image: image.image, size: image.size) }
            return BoardSheet(
                id: .generate(), name: SheetName(name)!,
                rounds: [Round(id: .generate(), columns: ColumnCount(pictures)!, panels: panels)!], marks: [])
        }
        try BoardFile.encode(Board(revision: Revision(7), sheets: sheets, comments: Comments()))
            .write(to: URL(filePath: folder.boardFile), options: .atomic)
        try read()
        present()
        drawing.choose(.arrow, selection: &selection)
    }

    var x: BoardSheet { status.board!.sheets[0] }
    var y: BoardSheet { status.board!.sheets[1] }
    var bytes: Data { get throws { try fileBytes(folder.boardFile) } }

    func read() throws {
        _ = status.apply(.success(try readSnapshot(folder.path)))
        editing.read(status)
        follow()
    }

    func show(_ sheet: BoardSheet) {
        _ = status.select(sheet.id, leaving: nil)
        follow()
    }

    private func follow() {
        selection.read(status.shownSheet, in: status.shown?.folderID)
        drawing.read(status.shownSheet, of: status.shown, isInDoubt: editing.isInDoubt, selection: &selection)
    }

    /// The frame numbered `sequence`, or the next one, reached the screen with `sheet`, or the one shown, drawn at `scale`.
    func present(_ sequence: Int? = nil, of sheet: BoardSheet? = nil, scale: Double = 1) {
        frames = sequence ?? frames + 1
        let sheet = sheet ?? status.shownSheet!
        drawing.present(
            PresentedFrame(
                sequence: frames, folder: id, sheet: sheet.id, marks: status.board?.revision, board: drawn(sheet, scale: scale)),
            selection: &selection)
    }

    func drawn(_ sheet: BoardSheet, scale: Double = 1) -> DrawnBoard {
        DrawnBoard(
            layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: scale, offset: DevicePoint(x: 0, y: 0))),
            viewport: Viewport(size: ViewSize(width: 1200, height: 800), backingScale: 1))
    }

    /// Presses at a point of the view and drags to another. The image of the first picture starts at (0,48), the second at (280,48).
    func drag(from start: (Double, Double), to end: (Double, Double)) {
        _ = drawing.press(at: ViewPoint(x: start.0, y: start.1), clicks: 1, selection: &selection)
        drawing.drag(to: ViewPoint(x: end.0, y: end.1), selection: &selection)
    }

    func release(at point: (Double, Double)) -> StrokeDrawing.Outcome {
        drawing.release(at: ViewPoint(x: point.0, y: point.1), selection: &selection)
    }

    /// Writes what `outcome` asks for, as the window does, and reads the board after it.
    func write(_ outcome: StrokeDrawing.Outcome) throws {
        guard case .write(let change, let folder) = outcome, case .write(let edit) = editing.mark(change, in: folder) else {
            throw TackError.boardNotFound(path: "expected a write, got \(outcome)")
        }
        let done = EditWrite(edit, on: URL(filePath: self.folder.path), in: WindowID()).perform()
        editing.ended(done.edit, done.outcome, in: status)
        drawing.ended(done.edit, done.outcome)
        try read()
    }

    /// Runs `tack edit` on X with one operation, at the revision the window read last.
    func edit(_ op: [String: Any]) throws {
        let batch: [String: Any] = ["revision": status.board!.revision.value, "ops": [op]]
        try JSONSerialization.data(withJSONObject: batch).write(to: URL(filePath: root.path("batch.json")))
        let result = try tack("edit", "b.tack", "--sheet", "X", "batch.json", in: root)
        try #require(result.status == 0, "\(result.stderr)")
    }

    func fields() -> [String] {
        guard let form = drawing.draft?.form else { return [] }
        return form.fields.map { form.text(for: $0) }
    }
}

extension DrawingWindow {
    /// The marks of X as board.json has them, without their ids.
    func records() throws -> [[String: Any]] {
        let stored = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let marks = try #require((stored["sheets"] as? [[String: Any]])?[0]["marks"] as? [[String: Any]])
        return marks.map { $0.filter { $0.key != "id" } }
    }

    /// Types `texts` in the fields of the draft, in their order.
    func type(_ texts: String...) {
        for (field, text) in zip(drawing.draft?.form.fields ?? [], texts) { drawing.setText(text, for: field) }
    }
}

private func arrow(_ from: (Double, Double), _ to: (Double, Double)) -> MarkShape {
    .arrow(
        MarkSegment(from: MarkPoint(x: from.0, y: from.1)!, to: MarkPoint(x: to.0, y: to.1)!)!,
        Stroke(width: MarkLength(10)!, color: MarkColor("#ff3b30")!))
}

private let changed = "The picture or sheet changed. Review the stroke."

@Test("A press goes to sheet Y in the frame on the screen, also when one of sheet X with the same image comes after it")
func lateFrameOfAnotherSheet() throws {
    let w = try DrawingWindow()
    w.show(w.y)
    w.drawing.choose(.arrow, selection: &w.selection)
    w.present(11, of: w.x)
    w.drag(from: (10, 68), to: (60, 78))
    #expect(w.release(at: (60, 78)) == .nothing)
    w.present(12, of: w.y)
    w.present(11, of: w.x)
    w.drag(from: (10, 68), to: (60, 78))
    w.present(10, of: w.y, scale: 2)
    try w.write(w.release(at: (60, 78)))
    #expect(w.x.marks == [] && w.y.marks.map(\.shape) == [arrow((10, 20), (60, 30))])
    #expect(w.y.marks.map(\.panel) == [w.y.rounds[0].panels[0].id])
}

@Test("A picture put before B during a stroke on it keeps the stroke for review, on X alone, and B gets it once it is applied again")
func insertionInterruptsStroke() throws {
    let w = try DrawingWindow(pictures: 3)
    let round = w.x.rounds[0], b = round.panels[1].id
    w.drag(from: (380, 98), to: (320, 78))
    try w.edit(["op": "insert", "panels": [round.panels[2].id.rawValue], "round": round.id.rawValue, "before": round.panels[0].id.rawValue])
    let bytes = try w.bytes
    try w.read()
    w.present()
    w.drawing.drag(to: ViewPoint(x: 600, y: 98), selection: &w.selection)
    #expect(w.drawing.draft == nil)
    #expect(w.release(at: (600, 98)) == .nothing)
    #expect(w.drawing.draft?.reason == changed && w.fields() == ["100", "50", "40", "30", "10", "#ff3b30"])
    w.show(w.y)
    #expect(w.drawing.draft == nil && w.drawing.tool == nil)
    w.show(w.x)
    #expect(try w.drawing.draft?.form.panel == b && w.bytes == bytes)
    try w.write(w.drawing.apply())
    #expect(w.x.marks.map(\.panel) == [b] && w.x.marks.map(\.shape) == [arrow((100, 50), (40, 30))])
    #expect(w.drawing.draft == nil && w.status.board?.revision == Revision(9))
}

@Test("Of three strokes drawn while the first is being written, the second is written after it and the third comes back to review")
func strokesWaitForEachOther() throws {
    let w = try DrawingWindow()
    var routing = AppRouting(bench: false, store: DraftStore(root: w.root.url.appending(path: "Drafts", directoryHint: .isDirectory)))
    var window: WindowID?
    for case .window(.resolve(let request, let url)) in routing.request(URL(filePath: w.folder.path)) {
        let found = Resolution(url, drafts: routing.drafts)
        for case .window(.openBoard(let id, _, _, _, _)) in routing.resolved(request, found, active: true) { window = id }
    }
    let id = try #require(window)
    func draw(atRow y: Double) throws -> [AppEffect] {
        w.drag(from: (10, 48 + y), to: (60, 48 + y))
        guard case .write(let change, let folder) = w.release(at: (60, 48 + y)), case .write(let edit) = w.editing.mark(change, in: folder)
        else { throw TackError.boardNotFound(path: "expected a stroke in row \(y)") }
        return routing.edit(edit, on: id)
    }
    /// Does `effects`, and gives what the window says.
    func take(_ effects: [AppEffect]) -> [String] {
        effects.flatMap { effect -> [String] in
            switch effect {
            case .edit(let write): return take(routing.edited(write.perform()))
            case .edited(let edit, let outcome, on: id):
                w.editing.ended(edit, outcome, in: w.status)
                w.drawing.ended(edit, outcome)
                return []
            case .window(.say(let news, on: id)): return news.message.map { [$0] } ?? []
            default: return ["\(effect)"]
            }
        }
    }
    let first = try draw(atRow: 10), second = try draw(atRow: 20), third = try draw(atRow: 30)
    let busy = "Couldn’t add the mark. Tack is still at work on the board."
    #expect(take(second) == [] && take(third) == [busy])
    #expect(w.drawing.draft?.reason == busy && w.fields() == ["10", "30", "60", "30", "10", "#ff3b30"])
    #expect(take(first) == [])
    try w.read()
    #expect(w.x.marks.map(\.shape) == [arrow((10, 10), (60, 10)), arrow((10, 20), (60, 20))])
    #expect(w.drawing.previews.map(\.shape) == [arrow((10, 10), (60, 10)), arrow((10, 20), (60, 20)), arrow((10, 30), (60, 30))])
    w.present()
    #expect(w.drawing.previews.map(\.shape) == [arrow((10, 30), (60, 30))])
}

@Test("Escape gives up a stroke for good, and one whose picture went before the write comes back to copy but not to that sheet")
func strokeNotWritten() throws {
    let w = try DrawingWindow(pictures: 2)
    let bytes = try w.bytes
    w.drag(from: (290, 68), to: (440, 118))
    w.drawing.cancel(selection: &w.selection)
    w.drawing.drag(to: ViewPoint(x: 300, y: 80), selection: &w.selection)
    #expect(w.release(at: (300, 80)) == .nothing)
    #expect(try w.drawing.draft == nil && w.drawing.tool == .arrow && w.bytes == bytes)

    w.drag(from: (290, 68), to: (440, 118))
    let stroke = w.release(at: (440, 118))
    try w.edit(["op": "deletePanel", "panels": [w.x.rounds[0].panels[1].id.rawValue]])
    try w.write(stroke)
    #expect(w.drawing.draft?.reason == "The picture or mark changed. Review it again.")
    #expect(w.fields() == ["10", "20", "160", "70", "10", "#ff3b30"])
    #expect(w.drawing.apply() == .refused(MarkFormError(field: nil, message: changed)))
    #expect(w.x.marks == [] && w.status.board?.revision == Revision(8))
    w.drawing.discard()
    #expect(w.drawing.draft == nil)
}

@Test("Background takes a line from a gap in points of the sheet, and once the pictures are gone a tool starts on the room left there")
func backgroundStrokes() throws {
    let w = try DrawingWindow(pictures: 2)
    w.drawing.choose(.line, selection: &w.selection)
    #expect(w.drawing.press(at: ViewPoint(x: 240, y: 68), clicks: 1, selection: &w.selection) == .chooseBackground)
    #expect(w.release(at: (300, 68)) == .nothing)
    w.drawing.choose(.background)
    w.drag(from: (240, 68), to: (300, 68))
    try w.write(w.release(at: (300, 68)))
    let line: [String: Any] = ["type": "line", "from": [240, 68], "to": [300, 68], "width": 10, "color": "#ff3b30"]
    #expect(try w.records() as NSArray == [line] as NSArray)

    try w.edit(["op": "deletePanel", "panels": w.x.rounds[0].panels.map(\.id.rawValue)])
    try w.read()
    w.present()
    w.drawing.choose(nil, selection: &w.selection)
    w.drawing.choose(.rectangle, selection: &w.selection)
    #expect(w.drawing.target == .background)
    w.drag(from: (40, 90), to: (10, 5))
    try w.write(w.release(at: (10, 5)))
    let box: [String: Any] = ["type": "rect", "from": [40, 90], "to": [10, 5], "width": 10, "color": "#ff3b30"]
    #expect(try w.records() as NSArray == [line, box] as NSArray)
    w.show(w.y)
    #expect(w.drawing.tool == nil && w.drawing.target == .picture)
}

@Test("A pen path whose picture went stays to be copied on its own sheet, with a point added, also in the window of the board saved meanwhile")
func penKeptForReview() throws {
    let w = try DrawingWindow(pictures: 2)
    w.drawing.choose(.pen, selection: &w.selection)
    w.drag(from: (1, 49), to: (9, 56))
    try w.edit(["op": "deletePanel", "panels": [w.x.rounds[0].panels[0].id.rawValue]])
    let bytes = try w.bytes
    try w.read()
    #expect(w.release(at: (9, 56)) == .nothing)
    #expect(w.drawing.draft?.reason == changed && w.fields() == ["1", "1", "1", "1", "9", "8", "10", "#ff3b30"])
    w.drawing.addPoint()
    let fields = ["1", "1", "1", "1", "9", "8", "9", "8", "10", "#ff3b30"]
    #expect(w.fields() == fields && !w.drawing.canApply)
    w.show(w.y)
    #expect(w.drawing.draft == nil && w.drawing.hasReviews && w.drawing.sheetToReview == w.x.id)
    w.drawing = StrokeDrawing(after: w.drawing)
    w.show(w.x)
    #expect(w.drawing.draft?.reason == changed && w.fields() == fields)
    #expect(w.drawing.apply() == .refused(MarkFormError(field: nil, message: changed)))
    #expect(try w.bytes == bytes)
}

@Test("A rectangle typed is stored as the same one drawn, a flat one is refused, and only a stroke on the board leaves its colour for the next")
func typedRectangle() throws {
    let w = try DrawingWindow()
    let picture = w.x.rounds[0].panels[0].id
    w.drawing.choose(.rectangle, selection: &w.selection)
    w.drag(from: (40, 78), to: (10, 53))
    try w.write(w.release(at: (10, 53)))
    let bytes = try w.bytes

    w.drawing.type(on: picture, selection: &w.selection)
    w.type("40", "30", "40", "5")
    #expect(w.drawing.apply() == .refused(MarkFormError(field: .endX, message: "Give the shape both width and height.")))
    w.type("40", "30", "10", "5", "10", "#ABCDEF")
    let box = MarkBox(from: MarkPoint(x: 40, y: 30)!, to: MarkPoint(x: 10, y: 5)!)!
    let preview = MarkShape.rect(box, Stroke(width: MarkLength(10)!, color: MarkColor("#abcdef")!))
    #expect(try w.drawing.previews.last?.shape == preview && w.bytes == bytes)
    try w.write(w.drawing.apply())
    let records = try w.records()
    #expect(records.count == 2 && records[1]["color"] as? String == "#abcdef")
    #expect(records.map { $0.filter { $0.key != "color" } as NSDictionary }.allSatisfy { $0 == [
        "type": "rect", "on": picture.rawValue, "from": [40, 30], "to": [10, 5], "width": 10,
    ] })

    let written = try w.bytes
    w.drawing.type(on: picture, selection: &w.selection)
    #expect(w.fields() == ["", "", "", "", "10", "#abcdef"])
    w.type("1", "2", "3", "4", "5", "#112233")
    w.drawing.discard()
    w.drawing.type(on: picture, selection: &w.selection)
    #expect(try w.fields() == ["", "", "", "", "10", "#abcdef"] && w.bytes == written)
    w.drawing.choose(.arrow, selection: &w.selection)
    w.drawing.type(on: picture, selection: &w.selection)
    #expect(w.fields() == ["", "", "", "", "10", "#ff3b30"])
}

extension DrawingWindow {
    /// Begins a note with a click, or with a drag to `end`, at a point of the view.
    @MainActor
    func beginNote(from start: (Double, Double), to end: (Double, Double)? = nil) throws -> NoteDraft {
        drawing.chooseNote(selection: &selection)
        drag(from: start, to: end ?? start)
        let outcome = release(at: end ?? start)
        guard case .note(let spot) = outcome, let draft = editing.beginNote(NoteForm(spot, style: drawing.noteStyle), in: status) else {
            throw TackError.boardNotFound(path: "expected a note, got \(outcome)")
        }
        return draft
    }

    /// Applies the note typed, and reads the board after it.
    @MainActor
    func applyNote() throws {
        guard case .write(let edit) = try editing.commit(in: status) else { throw TackError.boardNotFound(path: "no note to write") }
        let done = EditWrite(edit, on: URL(filePath: folder.path), in: WindowID()).perform()
        editing.ended(done.edit, done.outcome, in: status)
        drawing.ended(done.edit, done.outcome)
        try read()
    }

    /// The advice as the note typed is refused.
    @MainActor
    func refusal() -> NoteFormError? {
        do throws(NoteDraft.Failure) {
            _ = try editing.commit(in: status)
            return nil
        } catch {
            if case .field(let advice) = error { return advice }
            return nil
        }
    }

    /// Where the frame drawn last has the note of `draft`, in points of the view.
    @MainActor
    func box(of draft: NoteDraft) -> CGRect? {
        guard let preview = draft.preview, case .note(let note) = preview.shape else { return nil }
        return drawn(status.shownSheet!).ink(of: SetNote(note), on: preview.panel)?.box
    }
}

@MainActor
@Test("A note of one letter begun with a click at (97,4) of a picture 200 by 100 is 104 by 96: it does not fit there, and the board stays as it is until the person takes (96,4). With more lines it fits nowhere, and no other place is offered")
func noteAtTheEdgeOfAPicture() throws {
    let w = try DrawingWindow()
    let before = try w.bytes
    let draft = try w.beginNote(from: (97, 52))
    draft.form.setText("A", for: .note)
    let advice = try #require(w.refusal())
    let room = "The available space is 200 × 100 pixels."
    #expect(advice.message == "The note is 104 × 96 pixels. \(room) Use origin (96, 4).")
    #expect(advice.field == .originX && advice.suggestion == ScenePoint(x: 96, y: 4))
    for (words, height) in [("A\nB", 152), ("A\n\nB", 208)] {
        draft.form.setText(words, for: .note)
        let advice = try #require(w.refusal())
        #expect(advice.message == "The note is 104 × \(height) pixels. \(room) Change the width, size or words.")
        #expect(advice.suggestion == nil)
    }
    draft.form.setText("A", for: .note)
    draft.form.setOrigin(ScenePoint(x: 96, y: 4))
    #expect(try w.bytes == before)
    try w.applyNote()
    let picture = w.x.rounds[0].panels[0].id.rawValue
    #expect(try w.records() as NSArray == [[
        "type": "note", "on": picture, "at": [96, 4], "text": "A", "width": 104, "size": 40, "color": "#1a1a1a", "fill": "#ffe27a",
    ]] as NSArray)
}

@MainActor
@Test("Dragged to the left, a note begins where the pointer went, at the height of the press, and is as wide as the drag, also with more words. Its box shows under the pointer")
func noteDraggedToTheLeft() throws {
    let w = try DrawingWindow()
    w.drawing.chooseNote(selection: &w.selection)
    w.drag(from: (150, 60), to: (30, 100))
    #expect(w.drawing.noteBox?.frame == SceneRect(x: 30, y: 60, width: 120, height: 96))
    #expect(w.release(at: (30, 100)) == .note(NoteSpot(
        panel: w.x.rounds[0].panels[0].id, press: MarkPoint(x: 150, y: 12)!, end: MarkPoint(x: 30, y: 52)!,
        space: SceneSize(width: 200, height: 100))))
    #expect(w.drawing.noteBox == nil)
    let draft = try w.beginNote(from: (150, 60), to: (30, 100))
    draft.form.setText("Two words", for: .note)
    #expect([NoteField.originX, .originY, .width].map { draft.form.text(for: $0) } == ["30", "12", "120"])
}

@MainActor
@Test("A note typed at (10,4) of the second picture goes along as that becomes the first, and is written at (10,4) there. It shows until the marks on the screen have it, and the next one starts in its colours")
func noteGoesAlongWithItsPicture() throws {
    let w = try DrawingWindow(pictures: 2)
    let round = w.x.rounds[0]
    let (first, second) = (round.panels[0].id, round.panels[1].id)
    let draft = try w.beginNote(from: (290, 52))
    draft.form.setText("A", for: .note)
    draft.form.setText("#ffffff", for: .fill)
    #expect(w.box(of: draft) == CGRect(x: 290, y: 52, width: 104, height: 96))
    try w.edit(["op": "insert", "panels": [second.rawValue], "round": round.id.rawValue, "before": first.rawValue])
    try w.read()
    draft.read(w.status)
    #expect(w.box(of: draft) == CGRect(x: 10, y: 52, width: 104, height: 96))
    try w.applyNote()
    #expect(try w.records() as NSArray == [[
        "type": "note", "on": second.rawValue, "at": [10, 4], "text": "A", "width": 104, "size": 40, "color": "#1a1a1a", "fill": "#ffffff",
    ]] as NSArray)
    let note = Note(
        at: MarkPoint(x: 10, y: 4)!, text: NoteText("A")!, size: MarkLength(40)!, width: MarkLength(104)!, color: MarkColor("#1a1a1a")!,
        fill: MarkColor("#ffffff")!)
    #expect(w.drawing.previews == [StrokeDrawing.Preview(shape: .note(note), panel: second)])
    w.present()
    #expect(w.drawing.previews.isEmpty)
    #expect(w.drawing.noteStyle.fill == MarkColor("#ffffff")!)
}

extension DrawingWindow {
    /// Another program has X hold `marks` at `revision`, and the window reads it when `isRead`.
    func put(_ marks: [Mark], at revision: UInt64, isRead: Bool = true) throws {
        let board = Board(revision: Revision(revision), sheets: [x.with(marks: marks), y], comments: Comments())
        try BoardFile.encode(board).write(to: URL(filePath: folder.boardFile), options: .atomic)
        if isRead { try read() }
    }

    /// Has the numbers of `mark` typed.
    func open(_ mark: Mark) -> Bool { drawing.edit(mark.id) }

    /// The marks of X on disk.
    func marks() throws -> [Mark] { try folder.read().sheets[0].marks }

    /// Has the drawing ask for `change` as a drag or the arrow keys do, and gives what the window writes for it.
    func send(_ change: MarkChange?) throws -> EditWrite {
        let change = try #require(change)
        guard case .write(let edit) = editing.mark(change, in: id, before: selection.kept, after: selection.kept) else {
            throw TackError.boardNotFound(path: "nothing to write for \(change)")
        }
        drawing.send(change)
        return EditWrite(edit, on: URL(filePath: folder.path), in: WindowID())
    }

    func perform(_ write: EditWrite) {
        let done = write.perform()
        editing.ended(done.edit, done.outcome, in: status)
        drawing.ended(done.edit, done.outcome)
    }
}

private func stroke(_ shape: (MarkSegment, Stroke) -> MarkShape, _ from: (Double, Double), _ to: (Double, Double), width: Double, on panel: PanelID?)
    -> Mark {
    let line = MarkSegment(from: MarkPoint(x: from.0, y: from.1)!, to: MarkPoint(x: to.0, y: to.1)!)!
    return Mark(id: .generate(), panel: panel, shape: shape(line, Stroke(width: MarkLength(width)!, color: MarkColor("#164ac7")!)))
}

@Test("The lower of two arrows in one place gets width 3 and stays under the other one, which a click still hits. It shows with that width in place of its record until the marks on the screen have it")
func lowerArrowIsMadeNarrower() throws {
    let w = try DrawingWindow()
    w.drawing.choose(nil, selection: &w.selection)
    let picture = w.x.rounds[0].panels[0].id
    let (m, n) = (
        stroke(MarkShape.arrow, (10, 50), (180, 50), width: 10, on: picture), stroke(MarkShape.arrow, (10, 50), (180, 50), width: 10, on: picture))
    let narrow = stroke(MarkShape.arrow, (10, 50), (180, 50), width: 3, on: picture).shape
    try w.put([m, n], at: 8)
    w.present()
    #expect(w.open(m) && w.drawing.isTyping && w.fields() == ["10", "50", "180", "50", "10", "#164ac7"])
    #expect(w.drawing.previews.isEmpty && w.drawing.replaced.isEmpty)
    w.drawing.setText("3", for: .width)
    #expect(w.drawing.previews == [StrokeDrawing.Preview(shape: narrow, panel: picture)])
    #expect(w.drawing.replaced == [m.id])
    let outcome = w.drawing.apply()
    #expect(w.drawing.replaced == [m.id])
    try w.write(outcome)
    #expect(try w.marks() == [Mark(id: m.id, panel: picture, shape: narrow), n])
    #expect(w.drawing.replaced.isEmpty && w.drawing.previews.count == 1)
    w.present()
    #expect(w.drawing.previews.isEmpty)
    let hit = MarkHit.at(ScenePoint(x: 100, y: 98), marks: w.x.marks, layout: BoardLayout(w.x), scale: 1, backingScale: 1)
    #expect(hit == n.id)
    // The next arrow drawn starts as every first one does.
    w.drawing.choose(.arrow, selection: &w.selection)
    w.drawing.type(on: picture, selection: &w.selection)
    #expect(w.fields() == ["", "", "", "", "10", "#ff3b30"])
}

@Test("An arrow another program made 5 wide while the person typed 3 is written 3 wide only once they were told and saw that. So it is when the other write comes in between, and one that is gone by then is not put back")
func arrowChangedByTwo() throws {
    let w = try DrawingWindow()
    w.drawing.choose(nil, selection: &w.selection)
    func arrow(_ width: Double, as mark: Mark? = nil) -> Mark {
        let next = stroke(MarkShape.arrow, (10, 50), (180, 50), width: width, on: w.x.rounds[0].panels[0].id)
        return Mark(id: mark?.id ?? next.id, panel: next.panel, shape: next.shape)
    }
    let m = arrow(10), changed = "The picture or mark changed. Review it again."
    try w.put([m], at: 8)
    w.present()
    #expect(w.open(m))
    w.drawing.setText("3", for: .width)
    try w.put([arrow(5, as: m)], at: 9)
    // Theirs shows on the board, with what is typed over it.
    #expect(w.drawing.replaced.isEmpty && w.drawing.previews.count == 1)
    #expect(w.drawing.apply() == .refused(MarkFormError(field: nil, message: changed)))
    #expect(w.drawing.replaced.isEmpty)
    #expect(try w.marks() == [arrow(5, as: m)] && w.fields()[4] == "3")
    try w.write(w.drawing.apply())
    #expect(try w.marks() == [arrow(3, as: m)])

    #expect(w.open(m))
    w.drawing.setText("4", for: .width)
    let late = w.drawing.apply()
    try w.put([arrow(6, as: m)], at: 11, isRead: false)
    try w.write(late)
    #expect(try w.marks() == [arrow(6, as: m)])
    #expect(w.drawing.draft?.reason == changed && w.fields()[4] == "4" && w.drawing.replaced.isEmpty)
    try w.write(w.drawing.apply())
    #expect(try w.marks() == [arrow(4, as: m)] && w.drawing.draft == nil)

    #expect(w.open(m))
    w.drawing.setText("7", for: .width)
    try w.put([], at: 13)
    w.present()
    #expect(!w.drawing.canApply && w.drawing.previews.isEmpty && w.drawing.replaced.isEmpty)
    guard case .refused = w.drawing.apply() else {
        Issue.record("wrote a mark that is gone")
        return
    }
    #expect(try w.marks().isEmpty)
}

@Test("A line on the second picture goes onto the background and back without moving on the sheet, with the width typed meanwhile. On the first picture it would lie outside of it, and is not written there")
func lineChangesItsTarget() throws {
    let w = try DrawingWindow(pictures: 2)
    w.drawing.choose(nil, selection: &w.selection)
    let panels = w.x.rounds[0].panels
    let line = stroke(MarkShape.line, (10, 20), (30, 20), width: 4, on: panels[1].id)
    try w.put([line], at: 8)
    #expect(w.open(line))
    w.drawing.setText("6", for: .width)
    try w.drawing.retarget(to: nil)
    #expect(w.fields() == ["290", "68", "310", "68", "6", "#164ac7"])
    #expect(w.drawing.draft?.place == "Background")
    try w.drawing.retarget(to: panels[0].id)
    #expect(w.fields().prefix(4) == ["290", "20", "310", "20"])
    #expect(w.drawing.draft?.place == "Picture 1 · A")
    #expect(w.drawing.apply() == .refused(MarkFormError(field: .startX, message: "Start X must be from 0 to 200.")))
    try w.drawing.retarget(to: panels[1].id)
    #expect(w.fields().prefix(4) == ["10", "20", "30", "20"])
    try w.drawing.retarget(to: nil)
    try w.write(w.drawing.apply())
    let moved = stroke(MarkShape.line, (290, 68), (310, 68), width: 6, on: nil)
    #expect(try w.marks() == [Mark(id: line.id, panel: nil, shape: moved.shape)])
}

@MainActor
@Test("A note at (10,4) of the second picture goes onto the background at (290,52) with the words typed meanwhile, and is one edit to undo")
func noteChangesItsTarget() throws {
    let w = try DrawingWindow(pictures: 2)
    w.drawing.choose(nil, selection: &w.selection)
    func note(_ words: String, at point: (Double, Double), on panel: PanelID?) -> Mark {
        let note = Note(
            at: MarkPoint(x: point.0, y: point.1)!, text: NoteText(words)!, size: MarkLength(20)!, width: MarkLength(160)!,
            color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)
        return Mark(id: .generate(), panel: panel, shape: .note(note))
    }
    let old = note("old", at: (10, 4), on: w.x.rounds[0].panels[1].id)
    try w.put([old], at: 8)
    let opened = w.editing.editNote(old.id, in: w.status)
    let draft = try #require(opened)
    draft.form.setText("mine", for: .note)
    try draft.retarget(to: nil, in: w.status)
    #expect(!draft.needsReview && draft.panel == nil)
    #expect([NoteField.originX, .originY, .note].map { draft.form.text(for: $0) } == ["290", "52", "mine"])
    try w.applyNote()
    #expect(try w.marks() == [Mark(id: old.id, panel: nil, shape: note("mine", at: (290, 52), on: nil).shape)])
    guard case .write(let undo) = w.editing.step(.undo, in: w.status) else {
        Issue.record("nothing to undo")
        return
    }
    #expect(EditWrite(undo, on: URL(filePath: w.folder.path), in: WindowID()).perform().outcome.isSuccess)
    #expect(try w.marks() == [old])
}

extension Result {
    fileprivate var isSuccess: Bool { if case .success = self { true } else { false } }
}

@Test("Pressed three times before it is let go, the right arrow key moves a note from x 10 to 13 in one write. Pressed again before that is read, it goes on from there, and one Undo takes back each")
func notesMoveByTheArrowKeys() throws {
    let w = try DrawingWindow()
    w.drawing.choose(nil, selection: &w.selection)
    let note = Note(
        at: MarkPoint(x: 10, y: 4)!, text: NoteText("A")!, size: MarkLength(40)!, width: MarkLength(104)!, color: MarkDefaults.noteColor,
        fill: MarkDefaults.noteFill)
    let mark = Mark(id: .generate(), panel: w.x.rounds[0].panels[0].id, shape: .note(note))
    try w.put([mark], at: 8)
    w.present()
    func x() throws -> [Double] { try w.marks().map { if case .note(let note) = $0.shape { note.at.x } else { -1 } } }
    /// Presses the key `times` before it comes up.
    func press(_ times: Int) throws -> MarkChange? {
        let sheet = try #require(w.drawing.sheetToChange)
        var held = HeldMark()
        for _ in 0..<times { held.nudge(mark.id, .right, on: sheet, in: w.id) }
        guard case .change(let change) = held.endNudge() else { return nil }
        return change
    }
    let first = try w.send(press(3))
    #expect(try x() == [10])
    let second = try w.send(press(1))
    #expect(w.drawing.sheetToChange == nil)
    w.perform(first)
    #expect(try x() == [13] && w.folder.read().revision == Revision(9))
    w.perform(second)
    #expect(try x() == [14] && w.folder.read().revision == Revision(10))
    #expect(w.drawing.previews.count == 2 && w.drawing.replaced.isEmpty)
    try w.read()
    w.present()
    #expect(w.drawing.previews.isEmpty)
    for (places, revision) in [([13.0], UInt64(11)), ([10], 12)] {
        guard case .write(let undo) = w.editing.step(.undo, in: w.status) else {
            Issue.record("nothing to undo")
            return
        }
        w.perform(EditWrite(undo, on: URL(filePath: w.folder.path), in: WindowID()))
        #expect(try x() == places && w.folder.read().revision == Revision(revision))
        try w.read()
    }
    #expect(w.editing.history.next(.undo) == nil)
}
