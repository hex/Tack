import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

private func draftFrame(_ sheet: BoardSheet) -> DrawnBoard {
    DrawnBoard(layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
               viewport: Viewport(size: ViewSize(width: 1000, height: 2400), backingScale: 1))
}

@MainActor
@Test("A turned note clips at 90 pixels, offers its nearest origin and keeps incomplete fields through reflow and removal")
func turnedDraftOverflow() throws -> Void {
    let board = try transformBoard([300], height: 200)
    let id = try board.onDisk.panels[0].id
    let note = Note(at: MarkPoint(x: 20, y: 0)!, text: NoteText("A")!, size: MarkLength(25)!, width: MarkLength(120)!,
                    color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)
    let mark = Mark(id: .generate(), panel: id, shape: .note(note))
    try exportMarks([mark], on: board)
    try #require(try board.edit(at: 8, #"{"op":"place","id":"\#(id)","position":[10,20]}"#).status == 0)
    try #require(try board.edit(at: 9, #"{"op":"transform","id":"\#(id)","quarterTurns":1}"#).status == 0)
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(board.url.path)))
    var editing = BoardEditing()
    let opened = editing.editNote(mark.id, in: status)
    let draft = try #require(opened)
    let drawn = draftFrame(try board.onDisk.sheets[0])
    #expect(try draft.sceneOrigin() == ScenePoint(x: 120, y: 118))
    #expect(drawn.ink(of: SetNote(note), on: id)?.clip.width == 90)
    do throws(NoteFormError) {
        _ = try draft.form.apply()
        Issue.record("Accepted an upright note beyond the right edge")
    } catch {
        #expect(error.suggestion == ScenePoint(x: 20, y: 30))
    }
    draft.form.setOrigin(ScenePoint(x: 20, y: 30))
    let fixed = try draft.form.apply()
    #expect(fixed?.at == MarkPoint(x: 20, y: 30))
    let converted = try #require(NoteDraft(draft.form, editing: mark, in: status))
    try converted.retarget(to: nil, in: status)
    #expect(try converted.sceneOrigin() == ScenePoint(x: 90, y: 118))
    draft.form.setText("A\n\nB", for: .note)
    draft.form.setText("1.", for: .width)
    try #require(try board.edit(at: 10, #"{"op":"transform","id":"\#(id)","flipX":true}"#).status == 0)
    _ = status.apply(.success(try readSnapshot(board.url.path)))
    draft.read(status)
    #expect(throws: NoteDraft.Failure.review) { try converted.apply(in: status) }
    let reviewed = try converted.apply(in: status)
    #expect(reviewed?.to?.panel == nil && reviewed?.to != nil)
    #expect(draft.form.text(for: .width) == "1." && draft.form.text(for: .note) == "A\n\nB")
    try #require(try board.edit(at: 11, #"{"op":"deletePanel","panels":["\#(id)"]}"#).status == 0)
    _ = status.apply(.success(try readSnapshot(board.url.path)))
    let bytes = try board.bytes
    #expect(throws: NoteDraft.Failure.review) { try draft.apply(in: status) }
    #expect(draft.form.text(for: .note) == "A\n\nB" && draft.needsReview)
    #expect(try board.bytes == bytes)
}

@MainActor
@Test("At 1.37 a horizontal drag on a turned picture fixes the upper left as a second line grows")
func turnedDraftAnchor() throws -> Void {
    let board = try transformBoard([300], height: 200)
    let id = try board.onDisk.panels[0].id
    let turn = #"{"op":"transform","id":"\#(id)","quarterTurns":1,"scale":1.37}"#
    try #require(try board.edit(at: 7, turn).status == 0)
    let picture = try BoardLayout(board.onDisk.sheets[0]).placements[0]
    // Displayed left 60, top 50 and width 140 before scaling. The inverse gives y = 39.99999999999997.
    let spot = NoteSpot(panel: id, press: MarkPoint(x: 50, y: 0)!, end: MarkPoint(x: 85, y: 140)!,
                        space: picture.nativeSize, mapping: picture.mapping)
    var form = NoteForm(spot)
    form.setText("25", for: .size)
    form.setText("A", for: .note)
    let first = try form.apply()
    #expect(abs((first?.at.x ?? -1) - 10) < 1e-6)
    #expect(first?.at.y == 40)
    // As wide as this its limit, (width - 60) / 2, has more digits than an origin keeps.
    var odd = NoteForm(NoteSpot(panel: id, press: MarkPoint(x: 50, y: 0)!, end: MarkPoint(x: 85, y: 140.1234567)!,
                                space: picture.nativeSize, mapping: picture.mapping))
    odd.setText("25", for: .size)
    odd.setText("A", for: .note)
    let atEdge = try odd.apply()
    #expect(abs((atEdge?.at.y ?? -1) - 40.06172835) < 1e-6)
    form.setText("A\nB", for: .note)
    let second = try form.apply()
    #expect(abs((second?.at.x ?? -1) - 27.5) < 1e-6)
    #expect(abs((second?.at.y ?? -1) - 22.5) < 1e-6)
}

@MainActor
@Test("A saved note on a turned picture keeps its upper left on the sheet as lines are added, and an origin typed keeps its numbers")
func turnedNoteGrows() throws -> Void {
    let board = try transformBoard([300], height: 200)
    let id = try board.onDisk.panels[0].id
    let note = Note(at: MarkPoint(x: 100, y: 20)!, text: NoteText("A")!, size: MarkLength(25)!, width: MarkLength(120)!,
                    color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)
    let mark = Mark(id: .generate(), panel: id, shape: .note(note))
    try exportMarks([mark], on: board)
    try #require(try board.edit(at: 8, #"{"op":"transform","id":"\#(id)","quarterTurns":1}"#).status == 0)
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(board.url.path)))
    var editing = BoardEditing()
    let opened = editing.editNote(mark.id, in: status)
    let draft = try #require(opened)
    // One line is 60 high: its middle (160, 50) shows at x = 200 - 50 and y = 48 + 160.
    #expect(try draft.sceneOrigin() == ScenePoint(x: 90, y: 178))
    draft.form.setText("A\nB", for: .note)
    // Two lines are 95 high, so the middle that shows goes down by 17.5: native x.
    #expect(try draft.sceneOrigin() == ScenePoint(x: 90, y: 178))
    #expect(draft.form.text(for: .originX) == "117.5" && draft.form.text(for: .originY) == "2.5")
    draft.form.setText("30", for: .originX)
    #expect(try draft.form.preview()?.note.at == MarkPoint(x: 30, y: 2.5))
}

@Test("A mapped pixel is picked once and disappears when its column is cropped away or the picture is covered")
func mappedPinVisibility() throws -> Void {
    let board = try transformBoard([6, 6], height: 4)
    let ids = try board.onDisk.panels.map(\.id)
    let id = ids[0], pixel = CommentPixel(x: 1, y: 1)
    let place = #"{"op":"place","id":"\#(id)","position":[10,20]}"#
    let turn = #"{"op":"transform","id":"\#(id)","crop":[1,1,4,2],"flipX":true,"quarterTurns":1,"scale":2}"#
    try #require(try board.edit(at: 7, place, turn).status == 0)
    let sheet = try board.onDisk.sheets[0]
    let drawn = draftFrame(sheet)
    let tip = ViewPoint(x: 13, y: 75)
    var aim = PinAim(panel: id)
    aim.press(at: tip, in: drawn)
    #expect(aim.release(at: tip, in: drawn)?.pixel == pixel)
    let target = try #require(CommentTarget.pictures(in: [sheet])[id])
    let comments = try Comments().adding("Pin", on: id, seen: target, at: pixel, in: [id: target], after: Revision(8))
    let groups = try CommentList(comments, sheets: [sheet]).badges(on: sheet.id)
    let pins = SheetPins(groups, layout: drawn.layout)
    var shown: [PinBadge] = []
    pins.put(on: drawn, into: &shown)
    #expect(shown.map(\.tip) == [tip])
    #expect(try PinEntry(x: "5", y: "1").pixel(in: target.size).x == 5)
    #expect(throws: PinEntry.Failure.x(5)) { try PinEntry(x: "6", y: "1").pixel(in: target.size) }
    let crop = #"{"op":"transform","id":"\#(id)","crop":[2,1,3,2]}"#
    let cover = #"{"op":"place","id":"\#(ids[1])","position":[10,24]}"#
    let away = #"{"op":"place","id":"\#(ids[1])","position":[100,24]}"#
    for revision in [8, 9] {
        let result = revision == 8 ? try board.edit(at: revision, cover) : try board.edit(at: revision, away, crop)
        try #require(result.status == 0)
        let next = draftFrame(try board.onDisk.sheets[0])
        shown.removeAll()
        pins.put(on: next, into: &shown)
        #expect(shown.isEmpty && PinBadge.hit(tip, in: shown) == nil)
        #expect(next.pinRoom(at: pixel, on: id) == nil)
    }
}

@Test("A mirror of an eight-pixel square cancels a held pin even if the old frame returns")
func mirroredPinAim() throws -> Void {
    let board = try transformBoard([8], height: 8)
    let id = try board.onDisk.panels[0].id
    let before = draftFrame(try board.onDisk.sheets[0])
    let point = ViewPoint(x: 2.5, y: 51.5)
    var aim = PinAim(panel: id)
    aim.press(at: point, in: before)
    #expect(aim.pixel == CommentPixel(x: 2, y: 3))
    try #require(try board.edit(at: 7, #"{"op":"transform","id":"\#(id)","flipX":true}"#).status == 0)
    aim.follow(draftFrame(try board.onDisk.sheets[0]))
    #expect(aim.release(at: point, in: before) == nil)
}

@Test("A crop hides the pin but leaves the box visible and delivery unchanged through Done")
func mappedDrawingDelivery() throws -> Void {
    let board = try transformBoard([922], height: 2054)
    let sheets = try board.onDisk.sheets
    let id = sheets[0].rounds[0].panels[0].id
    let item = TackCore.Comment(number: 5, panel: id, at: CommentPixel(x: 40, y: 60), text: "Here",
                                drawings: [commentArrow, commentBox], state: .open)
    let comments = try Comments(nextNumber: 6, nextBatch: 3, items: [item], batches: [],
                                targets: CommentTarget.pictures(in: sheets), revision: Revision(7))
    try BoardFile.encode(Board(revision: Revision(7), sheets: sheets, comments: comments)).write(to: URL(filePath: board.file))
    try board.send()
    let folder = try board.opened
    let directory = try WaitDirectory(at: board.folder.url.appending(path: "wait"))
    _ = try folder.wait(until: .now, in: directory)
    let transform = #"{"op":"transform","id":"\#(id)","crop":[50,20,60,90],"quarterTurns":1}"#
    try #require(try board.edit(at: 9, transform).status == 0)
    let current = try board.onDisk
    let drawn = draftFrame(current.sheets[0])
    let row = try #require(CommentList(of: current).row(5))
    #expect(drawn.pinRoom(at: CommentPixel(x: 40, y: 60), on: id) == nil)
    let projection = try #require(CommentProjection(row, in: drawn.layout, hidesPins: false, allSheets: false))
    #expect(projection.clips == [drawn.layout.placements[0].imageFrame])
    #expect(projection.marks.count == 2)
    try Data(#"{"revision":10,"ops":[{"number":5}]}"#.utf8).write(to: board.folder.url.appending(path: "done.json"))
    try board.run("done", "Review.tack", "done.json")
    let data = try JSONEncoder().encode(folder.replay(3))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["batch"] as? Int == 3 && json["revision"] as? Int == 11 && json["sentRevision"] as? Int == 8)
    let replay = try #require((json["comments"] as? [[String: Any]])?.first)
    #expect(replay["done"] as? Bool == true && replay["at"] as? [Int] == [40, 60])
    #expect(replay["crop"] as? [Int] == [0, 0, 168, 188])
    let drawings = try #require(replay["drawings"] as? [[String: Any]])
    #expect(drawings.compactMap { $0["to"] as? [Int] } == [[40, 60], [80, 90]])
    let crop = try folder.cropComment(5, to: board.folder.url.appending(path: "after.png"))
    #expect(crop.crop == [0, 0, 168, 188])
}

@Test("A cover splits the drawing clip while typed endpoints still use the full original")
func splitDrawingClip() throws -> Void {
    let board = try transformBoard([100, 20], height: 100)
    let ids = try board.onDisk.panels.map(\.id)
    let crop = #"{"op":"transform","id":"\#(ids[0])","crop":[10,10,80,80]}"#
    let cover = #"{"op":"place","id":"\#(ids[1])","position":[40,0]}"#
    try #require(try board.edit(at: 7, crop, cover).status == 0)
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(board.url.path)))
    var editing = BoardEditing()
    editing.begin(commentOn: ids[0], in: status)
    let drawn = draftFrame(try board.onDisk.sheets[0])
    let draft = try #require(editing.comment)
    var ink = CommentDrawingDraft(draft)
    try ink.press(.arrow, at: ViewPoint(x: 12, y: 60), in: drawn)
    try ink.release(at: ViewPoint(x: -8, y: 88), in: drawn)
    var form = try ink.form(at: 0)
    #expect(form.text(for: .endX) == "10" && form.text(for: .endY) == "50")
    form.setText("100", for: .endX)
    try ink.apply(form)
    editing.setDrawings(ink.drawings)
    let changed = try #require(editing.comment)
    let projection = try #require(CommentProjection(changed, in: drawn.layout, hidesPins: false, allSheets: false))
    #expect(Set(projection.clips) == [SceneRect(x: 0, y: 48, width: 40, height: 80),
                                      SceneRect(x: 60, y: 48, width: 20, height: 80)])
    #expect(projection.marks.count == 2)
}
