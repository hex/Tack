import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

@Test("A held line follows the visible axes and all four crop edges take a handle")
func mappedLineEdges() throws -> Void {
    let board = try transformBoard([6], height: 4)
    let id = try board.onDisk.panels[0].id
    let place = #"{"op":"place","id":"\#(id)","position":[10,20]}"#
    let turn = #"{"op":"transform","id":"\#(id)","crop":[1,1,4,2],"flipX":true,"quarterTurns":1,"scale":2}"#
    try #require(try board.edit(at: 7, place).status == 0)
    try #require(try board.edit(at: 8, turn).status == 0)
    let sheet = try board.onDisk.sheets[0]
    let layout = BoardLayout(sheet)
    let drawn = DrawnBoard(layout: layout, projection: Projection(camera: Camera(scale: 8, offset: DevicePoint(x: 0, y: 0))),
                           viewport: Viewport(size: ViewSize(width: 200, height: 800), backingScale: 1))
    let line = exportLine(on: id, from: 1.5, to: 4, y: 1.5, color: "#ff0000", width: 1)
    let edit = try MarkReshape(line, in: layout)
    let start = ScenePoint(x: 13, y: 75), end = ScenePoint(x: 11, y: 75)
    #expect(edit.handles().first?.point == start)
    let moved = try #require(try edit.drag(from: start, to: end))
    let nudged = try edit.nudge(.left, count: 2)
    #expect(moved == nudged)
    #expect(moved == exportLine(on: id, from: 1.5, to: 4, y: 2.5, color: "#ff0000", width: 1).shape)
    let result = try MarkReshape(Mark(id: line.id, panel: id, shape: moved), in: layout).retarget(to: nil)
    #expect(result.handles().map(\.point) == [end, ScenePoint(x: 11, y: 70)])
    var pen = try MarkMapping(at: drawn.viewPoint(of: start), in: drawn, tool: .pen, target: .picture)
    try pen.move(to: drawn.viewPoint(of: ScenePoint(x: 9, y: 73)), in: drawn)
    #expect(pen.points.last == MarkPoint(x: 2.25, y: 3))
    for (x, y, u, v) in [(1, 2, 12, 76), (5, 2, 12, 68), (3, 1, 14, 72), (3, 3, 10, 72)] {
        let edge = exportLine(on: id, from: Double(x), to: 2, y: Double(y), color: "#ff0000", width: 1)
        let point = drawn.viewPoint(of: ScenePoint(x: Double(u), y: Double(v)))
        #expect(try MarkReshape(edge, in: layout).handle(at: point, in: drawn) == .start)
    }
}

@Test("A mirror after release refuses a stroke, a nudge and a change of target without spending a revision")
func mirrorAfterRelease() throws -> Void {
    let board = try transformBoard([8], height: 8)
    let id = try board.onDisk.panels[0].id
    let line = exportLine(on: id, from: 1, to: 3, y: 2, color: "#ff0000", width: 1)
    try exportMarks([line], on: board)
    let before = try readSnapshot(board.url.path)
    let sheet = before.board.sheets[0]
    var drawing = StrokeDrawing(), selection = BoardSelection()
    drawing.read(sheet, of: before, isInDoubt: false, selection: &selection)
    let opened = drawing.edit(line.id)
    try #require(opened)
    drawing.setText("4", for: .width)
    try drawing.retarget(to: nil)
    var held = try MarkGesture(line, on: sheet, in: before.folderID, input: .key(.right))
    try held.nudge()
    var released = held
    let proposal = released.release()
    let nudge = try #require(proposal)
    let stroke = try #require(MarkChange(adding: line.shape, to: id, on: sheet))
    let background = try MarkReshape(line, in: BoardLayout(sheet)).retarget(to: nil).mark
    let conversion = try #require(MarkChange(retargeting: line, to: background, on: sheet))
    try #require(try board.edit(at: 8, #"{"op":"transform","id":"\#(id)","flipX":true}"#).status == 0)
    let bytes = try board.bytes
    let after = try board.onDisk
    let shown = try readSnapshot(board.url.path)
    drawing.read(after.sheets[0], of: shown, isInDoubt: false, selection: &selection)
    let attempt = drawing.apply()
    guard case .refused = attempt else {
        Issue.record("Applied a conversion from a mirrored source")
        return
    }
    #expect(drawing.draft?.form.text(for: .width) == "4")
    held.read(after.sheets[0], in: before.folderID)
    #expect(held.isCapturing && held.preview == nil)
    let cancelled = held.release()
    #expect(cancelled == nil)
    for change in [stroke, nudge, conversion] {
        let place = after.place(of: after.sheets[0], at: before.folder.path)
        #expect(throws: TackError.picturesChanged(place: place)) {
            try before.folder.makeMark(change, in: before.folderID, isHistory: false) { _ in Issue.record("Stale write") }
        }
        #expect(try board.bytes == bytes)
    }
}

@Test("A crop limits fresh ink but Undo restores the original under the crop")
func mappedCropHistory() throws -> Void {
    let board = try transformBoard([6], height: 4)
    let id = try board.onDisk.panels[0].id
    let old = exportLine(on: id, from: 0, to: 2, y: 1, color: "#ff0000", width: 1)
    try exportMarks([old], on: board)
    let before = try readSnapshot(board.url.path)
    let crop = #"{"op":"transform","id":"\#(id)","crop":[1,1,4,2]}"#
    try #require(try board.edit(at: 8, crop).status == 0)
    let sheet = try board.onDisk.sheets[0]
    #expect(sheet.marks == [old])
    let op: [String: Any] = ["op": "create", "type": "line", "on": id.rawValue, "from": [0, 1], "to": [2, 1]]
    let batch = board.folder.url.appending(path: "outside.json")
    try JSONSerialization.data(withJSONObject: ["revision": 9, "ops": [op]]).write(to: batch)
    let refused = try tack("mark", "Review.tack", batch.path, in: board.folder)
    #expect(refused.status != 0 && refused.stderr.contains("mark-out-of-bounds"))
    let bad = try #require(MarkChange(adding: old.shape, to: id, on: sheet))
    #expect(throws: TackError.self) {
        try before.folder.makeMark(bad, in: before.folderID, isHistory: false) { _ in Issue.record("Outside crop") }
    }
    let edge = exportLine(on: id, from: 1, to: 5, y: 3, color: "#ff0000", width: 1)
    let replacement = Mark(id: old.id, panel: id, shape: edge.shape)
    let change = try #require(MarkChange(from: old, to: replacement, on: sheet))
    var made: MarkChange?
    let written = try before.folder.makeMark(change, in: before.folderID, isHistory: false) { made = $0 }
    #expect(written.revision == Revision(10))
    try #require(try board.edit(at: 10, #"{"op":"transform","id":"\#(id)","crop":[2,1,3,2]}"#).status == 0)
    let undo = try #require(made).reversed
    let restored = try before.folder.makeMark(undo, in: before.folderID, isHistory: true) { _ in }
    #expect(restored.sheets[0].marks == [old])
    try #require(try board.edit(at: 12, #"{"op":"transform","id":"\#(id)"}"#).status == 0)
    #expect(try board.onDisk.sheets[0].marks == [old])
}

@Test("A turned note stays upright, widens from the left edge and must fit both spaces")
func mappedNoteWidth() throws -> Void {
    let board = try transformBoard([200], height: 160)
    let id = try board.onDisk.panels[0].id
    let turn = #"{"op":"transform","id":"\#(id)","quarterTurns":1,"scale":2}"#
    try #require(try board.edit(at: 7, turn).status == 0)
    let sheet = try board.onDisk.sheets[0]
    func note(_ x: Double, _ y: Double, _ width: Double) -> Mark {
        let words = Note(at: MarkPoint(x: x, y: y)!, text: NoteText("A")!, size: MarkLength(40)!, width: MarkLength(width)!,
                         color: MarkColor("#1a1a1a")!, fill: MarkColor("#ffe27a")!)
        return Mark(id: .generate(), panel: id, shape: .note(words))
    }
    let layout = BoardLayout(sheet)
    let edit = try MarkReshape(note(30, 30, 104), in: layout)
    let handle = ScenePoint(x: 268, y: 212)
    #expect(edit.handles().first?.point == handle)
    let resized = try edit.drag(from: handle, to: ScenePoint(x: 308, y: 212), handle: .width)
    #expect(resized == note(20, 20, 124).shape)
    // With its middle at native y = 35 the left edge of the note is that of the crop, which is no whole pixel of the sheet.
    let crop = #"{"op":"transform","id":"\#(id)","crop":[3,5,197,151],"quarterTurns":3,"scale":1.37}"#
    try #require(try board.edit(at: 8, crop).status == 0)
    let cropped = BoardLayout(try board.onDisk.sheets[0])
    let small = Note(at: MarkPoint(x: 60, y: 11)!, text: NoteText("A")!, size: MarkLength(20)!, width: MarkLength(60)!,
                     color: MarkColor("#1a1a1a")!, fill: MarkColor("#ffe27a")!)
    let flush = try MarkReshape(Mark(id: .generate(), panel: id, shape: .note(small)), in: cropped)
    let edge = try #require(flush.handles().first).point
    let narrowed = try flush.drag(from: edge, to: ScenePoint(x: edge.x - 3 * 207 / 151, y: edge.y), handle: .width)
    guard case .note(let narrow) = try #require(narrowed) else { return }
    #expect(abs(narrow.width.value - 57) < 1e-9 && abs(narrow.at.x - 61.5) < 1e-9 && abs(narrow.at.y - 9.5) < 1e-9)
    // Native x ends at 201 in the first. The upright half-width 52 crosses the edge at native y = 48 in the second.
    // Both are told the room as the turned picture shows it.
    for (x, y, fit) in [(97.0, 30.0, ScenePoint(x: 96, y: 30)), (30, 0, ScenePoint(x: 30, y: 4))] {
        let place = try board.onDisk.place(of: sheet, at: board.url.path)
        let refusal = TackError.noteOutOfBounds(
            source: "Mark", at: "at", point: MarkPoint(x: x, y: y)!, box: SceneSize(width: 104, height: 96), space: id.rawValue,
            size: SceneSize(width: 160, height: 200), suggestion: fit)
        #expect(throws: refusal) { try note(x, y, 104).check(on: sheet, at: place, comesBack: false) }
    }
}

@Test("A new cover interrupts a held stroke and its numbers survive the release")
func mappedStrokeCover() throws -> Void {
    let board = try transformBoard([8, 8], height: 8)
    let before = try readSnapshot(board.url.path)
    let sheet = before.board.sheets[0], ids = before.board.panels.map(\.id)
    let drawn = DrawnBoard(layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 8, offset: DevicePoint(x: 0, y: 0))),
                           viewport: Viewport(size: ViewSize(width: 800, height: 600), backingScale: 1))
    var drawing = StrokeDrawing(), selection = BoardSelection()
    drawing.read(sheet, of: before, isInDoubt: false, selection: &selection)
    drawing.choose(.line, selection: &selection)
    drawing.present(PresentedFrame(sequence: 1, folder: before.folderID, sheet: sheet.id, marks: nil, board: drawn), selection: &selection)
    let press = drawing.press(at: ViewPoint(x: 8, y: 400), clicks: 1, selection: &selection)
    try #require(press == nil)
    drawing.drag(to: ViewPoint(x: 48, y: 408), selection: &selection)
    let line = exportLine(on: ids[0], from: 1, to: 6, y: 2, color: "#ff0000", width: 1)
    let change = try #require(MarkChange(adding: line.shape, to: ids[0], on: sheet))
    let cover = #"{"op":"place","id":"\#(ids[1])","position":[4,0]}"#
    try #require(try board.edit(at: 7, cover).status == 0)
    let after = try readSnapshot(board.url.path)
    drawing.read(after.board.sheets[0], of: after, isInDoubt: false, selection: &selection)
    #expect(drawing.isPressing)
    let outcome = drawing.release(at: ViewPoint(x: 56, y: 416), selection: &selection)
    #expect(outcome == .nothing && !drawing.isPressing)
    #expect(drawing.draft?.reason == MarkRefusal.changed.message)
    #expect(drawing.draft?.form.text(for: .endX) == "6")
    #expect(change.made(on: after.board) == nil)
}

@Test("A mark changed in place goes with its picture, and a stroke drawn where that lay is refused")
func changeFollowsPicture() throws -> Void {
    let board = try transformBoard([8, 8], height: 8)
    let ids = try board.onDisk.panels.map(\.id)
    let onPicture = exportLine(on: ids[0], from: 1, to: 3, y: 2, color: "#ff0000", width: 1)
    let onSheet = exportLine(on: nil, from: 1, to: 3, y: 2, color: "#ff0000", width: 1)
    try exportMarks([onPicture, onSheet], on: board)
    let sheet = try board.onDisk.sheets[0]
    let longer = exportLine(on: nil, from: 1, to: 5, y: 2, color: "#ff0000", width: 1).shape
    try #require(try board.edit(at: 8, #"{"op":"place","id":"\#(ids[0])","position":[40,30]}"#).status == 0)
    let after = try board.onDisk
    for mark in [onPicture, onSheet] {
        let changed = Mark(id: mark.id, panel: mark.panel, shape: longer)
        let change = try #require(MarkChange(from: mark, to: changed, on: sheet))
        #expect(change.made(on: after)?.marks.first { $0.id == mark.id } == changed)
        let stroke = try #require(MarkChange(adding: longer, to: mark.panel, on: sheet))
        #expect(stroke.made(on: after) == nil)
    }
}

@Test("A note under way is as wide as the pointer went across a turned picture, and one typed begins at the corner that shows")
func mappedNoteBox() throws -> Void {
    let board = try transformBoard([200], height: 160)
    let id = try board.onDisk.panels[0].id
    try #require(try board.edit(at: 7, #"{"op":"transform","id":"\#(id)","quarterTurns":1,"scale":2}"#).status == 0)
    let shown = try readSnapshot(board.url.path)
    let sheet = shown.board.sheets[0]
    let drawn = DrawnBoard(layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
                           viewport: Viewport(size: ViewSize(width: 800, height: 600), backingScale: 1))
    var drawing = StrokeDrawing(), selection = BoardSelection()
    drawing.read(sheet, of: shown, isInDoubt: false, selection: &selection)
    drawing.chooseNote(selection: &selection)
    let typed = drawing.beginNote(on: id, selection: &selection)
    #expect(typed?.press == MarkPoint(x: 0, y: 160))
    drawing.present(PresentedFrame(sequence: 1, folder: shown.folderID, sheet: sheet.id, marks: nil, board: drawn), selection: &selection)
    let press = drawing.press(at: ViewPoint(x: 300, y: 100), clicks: 1, selection: &selection)
    try #require(press == nil)
    drawing.drag(to: ViewPoint(x: 100, y: 130), selection: &selection)
    // One line of 40 is 96 high, twice that at this scale.
    #expect(drawing.noteBox?.frame == SceneRect(x: 100, y: 100, width: 200, height: 192))
}
