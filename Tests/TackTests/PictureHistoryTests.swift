import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

private func pictureEdit(_ commit: BoardEditing.Commit) throws -> BoardEdit {
    guard case .write(let edit) = commit else {
        throw TackError.boardNotFound(path: "expected a write, got \(commit)")
    }
    return edit
}

@Test("A watcher echo leaves one move to undo and the appended round follows it both ways")
func pictureHistoryAcrossAppend() throws -> Void {
    let board = try transformBoard([200], height: 100)
    let folder = try board.identity
    var status = BoardStatus()
    var editing = BoardEditing()
    func read() throws -> Void {
        _ = status.apply(.success(try readSnapshot(board.url.path)))
        editing.read(status)
    }
    try read()
    let sheet = try #require(status.shownSheet)
    let panel = sheet.rounds[0].panels[0]
    let before = BoardSelection.Kept(.round(sheet.rounds[0].id))
    let after = BoardSelection.Kept(.picture(panel.id))
    let down = try SheetPosition(x: 0, y: 400, image: panel.transform.displayed, band: 48)
    let move = try #require(PictureChange(on: sheet, lead: panel.id, positions: [panel.id: down]))
    let edit = try pictureEdit(editing.make(move, in: folder, before: before, after: after))
    #expect(edit.announcement == nil && edit.selects == nil && !edit.isOfTypedComment)
    let done = EditWrite(edit, on: board.url, in: WindowID()).perform()
    _ = try done.outcome.get()
    try read()
    #expect(status.board?.revision == Revision(8) && editing.history.next(.undo) == nil)
    editing.ended(done.edit, done.outcome, in: status)
    try read()
    #expect(done.edit.change == .picture(move.recorded))
    #expect(editing.history.next(.undo)?.change == done.edit.change)
    try board.run("add", "Review.tack", "image0.png=B")
    try read()
    #expect(status.board?.revision == Revision(9))
    for step in [HistoryStep.undo, .redo] {
        let request = try pictureEdit(editing.step(step, in: status))
        #expect(request.selects == (step == .undo ? before : after))
        let completed = EditWrite(request, on: board.url, in: WindowID()).perform()
        _ = try completed.outcome.get()
        editing.ended(completed.edit, completed.outcome, in: status)
        try read()
        let current = try #require(status.shownSheet)
        try #require(current.rounds.count == 2)
        #expect(status.board?.revision == Revision(step == .undo ? 10 : 11))
        #expect(BoardLayout(current).placements[1].labelFrame.minY == (step == .undo ? 228 : 628))
        #expect(editing.history.next(step) == nil)
    }

    // Another writer moves A one pixel. A refused Undo must still offer the original step for Skip.
    let entry = try #require(editing.history.next(.undo))
    let undo = try pictureEdit(editing.step(.undo, in: status))
    let shifted = #"{"op":"place","id":"\#(panel.id)","position":[0,401]}"#
    try #require(try board.edit(at: 11, shifted).status == 0)
    let refused = EditWrite(undo, on: board.url, in: WindowID()).perform()
    editing.ended(refused.edit, refused.outcome, in: status)
    guard case .failure(let reason) = refused.outcome else {
        Issue.record("Undid another writer’s move")
        return
    }
    #expect(undo.news(of: reason).offers == [.cancel, .skip(.undo, entry)])
    #expect(editing.history.next(.undo) == entry && editing.history.next(.redo) == nil)
    #expect(try board.onDisk.revision == Revision(12))
}

@Test("A covered snap target refuses the whole move and leaves no undo step")
func pictureHistorySnapConflict() throws -> Void {
    let board = try transformBoard([30, 30, 30], height: 30)
    let folder = try board.identity
    let sheet = try board.onDisk.sheets[0]
    let ids = sheet.rounds[0].panels.map(\.id)
    let to = try SheetPosition(x: 80, y: 0, image: SheetSize(width: 30, height: 30)!, band: 48)
    let move = try #require(PictureChange(on: sheet, lead: ids[0], positions: [ids[0]: to], snapTargets: [ids[1]]))
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(board.url.path)))
    var editing = BoardEditing()
    editing.read(status)
    editing.begin(.picture(ids[0]), in: status)
    #expect(editing.make(move, in: folder) == .nothing)
    editing.cancel()
    let idle = PictureChange(on: sheet, lead: ids[0])
    #expect(editing.make(idle, in: folder) == .nothing)
    let edit = try pictureEdit(editing.make(move, in: folder))
    editing.ended(edit, .failure(.busy), in: status)
    #expect(edit.news(of: .busy).message == "Tack is still at work on the board.")
    #expect(editing.history.next(.undo) == nil)
    // B starts at 30 + 80. C covers it without changing A or B.
    let cover = #"{"op":"place","id":"\#(ids[2])","position":[110,0]}"#
    try #require(try board.edit(at: 7, cover).status == 0)
    let bytes = try board.bytes
    let done = EditWrite(edit, on: board.url, in: WindowID()).perform()
    editing.ended(done.edit, done.outcome, in: status)
    guard case .failure(let refusal) = done.outcome else {
        Issue.record("Covered snap landed")
        return
    }
    #expect(refusal.isConflict)
    #expect(edit.news(of: refusal).message == "The board or selection changed. Select again.")
    #expect(try board.bytes == bytes)
    #expect(editing.history.next(.undo) == nil && editing.history.next(.redo) == nil)
}

@Test("An uncertain pair of mirrors earns no step at 7 or one at 8, and Undo preserves a line added at 9")
func pictureHistoryAfterReread() throws -> Void {
    let board = try transformBoard([8, 8], height: 8)
    let folder = try board.identity
    var editing = BoardEditing()
    var status = BoardStatus()
    func read() throws -> Void {
        _ = status.apply(.success(try readSnapshot(board.url.path)))
        editing.read(status)
    }
    try read()
    let sheet = try #require(status.shownSheet)
    let panels = sheet.rounds[0].panels
    let transforms = Dictionary(uniqueKeysWithValues: panels.map { ($0.id, $0.transform.mirroredHorizontally()) })
    let mirror = try #require(PictureChange(on: sheet, lead: panels[0].id, transforms: transforms))
    let edit = try pictureEdit(editing.make(mirror, in: folder))
    editing.ended(edit, .failure(.mayHaveLanded), in: status)
    try read()
    #expect(editing.make(mirror, in: folder) == .refused(.notEdited(edit, .mayHaveLanded)))
    #expect(edit.news(of: .mayHaveLanded).offers == [.reload])
    #expect(edit.news(of: .mayHaveLanded).message == "The edit may have landed. Reload before trying again.")
    editing.reread()
    try read()
    #expect(!editing.isInDoubt && editing.history.next(.undo) == nil)
    let retry = try pictureEdit(editing.make(mirror, in: folder))
    let done = EditWrite(retry, on: board.url, in: WindowID()).perform()
    _ = try done.outcome.get()
    #expect(try board.onDisk.revision == Revision(8))
    editing.ended(done.edit, .failure(.mayHaveLanded), in: status)
    #expect(editing.isInDoubt && editing.history.next(.undo) == nil)
    let line = exportLine(on: panels[0].id, from: 1, to: 6, y: 2, color: "#ff0000", width: 1)
    try exportMarks([line], on: board)
    try read()
    try read()
    #expect(!editing.isInDoubt && editing.history.next(.undo)?.change == .picture(mirror.recorded))
    let undo = try pictureEdit(editing.step(.undo, in: status))
    let restored = EditWrite(undo, on: board.url, in: WindowID()).perform()
    _ = try restored.outcome.get()
    editing.ended(restored.edit, restored.outcome, in: status)
    try read()
    let ten = try board.onDisk
    #expect(ten.revision == Revision(10) && ten.sheets[0].marks == [line])
    #expect(ten.panels.map(\.transform.flipX) == [false, false])
    #expect(editing.history.next(.undo) == nil && editing.history.next(.redo)?.change == .picture(mirror.recorded))
}

@Test("A crop lands on its picture where another writer put that meanwhile, and a width matched to a picture scaled since is refused")
func pictureChangeAfterReorder() throws -> Void {
    let board = try transformBoard([30, 30, 30], height: 30)
    let sheet = try board.onDisk.sheets[0]
    let round = sheet.rounds[0].id
    let ids = sheet.rounds[0].panels.map(\.id)
    var crop = try #require(CropSession(on: sheet, picture: ids[1]))
    try crop.typed(left: 5, top: 0, right: 30, bottom: 20)
    // C goes before A, which puts B at 220 rather than 110.
    let reorder = #"{"op":"insert","panels":["\#(ids[2])"],"round":"\#(round)","before":"\#(ids[0])"}"#
    try #require(try board.edit(at: 7, reorder).status == 0)
    let applied = crop.apply()
    let nine = try board.opened.make(try #require(applied), in: board.identity) { _ in }
    let cropped = BoardLayout(nine.sheets[0]).placements[2]
    #expect(nine.revision == Revision(9) && cropped.panel.id == ids[1] && cropped.imageFrame.minX == 220)
    #expect(cropped.panel.transform.crop == .init(x: 5, y: 0, width: 25, height: 20))

    let match = try #require(try PictureAdjustment.match(.width).change(
        on: nine.sheets[0], laidOut: BoardLayout(nine.sheets[0]), selected: [ids[0], ids[1]], lead: ids[0])).change
    try #require(try board.edit(at: 9, #"{"op":"transform","id":"\#(ids[0])","scale":2}"#).status == 0)
    let ten = try board.onDisk
    #expect(throws: TackError.editConflict(place: ten.place(of: ten.sheets[0], at: board.folder.path("Review.tack")))) {
        try board.opened.make(match, in: board.identity) { _ in Issue.record("A width of 30 was written beside one of 60") }
    }
    #expect(try board.onDisk == ten)
}
