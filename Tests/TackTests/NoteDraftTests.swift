import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

@MainActor
@Test("A click follows its picture without losing automatic width, invalid digits or four bytes of text")
func noteDraftFollowsPicture() throws {
    let board = try CommentedBoard("AB")
    let id = try board.picture("B")
    let sheet = try board.onDisk.sheets[0]
    let round = sheet.rounds[0]
    let folder = try board.identity
    func status(_ panels: [Panel], _ revision: UInt64) throws -> BoardStatus {
        let rounds = [Round(id: round.id, columns: ColumnCount(2)!, panels: panels)!]
        let output = Board(revision: Revision(revision), sheets: [sheet.with(rounds: rounds)], comments: Comments())
        var result = BoardStatus()
        _ = result.apply(.success(BoardSnapshot(folder: try board.opened, board: output, folderID: folder)))
        return result
    }
    let initial = try status(round.panels, 6)
    var editing = BoardEditing()
    let form = NoteForm(press: MarkPoint(x: 10, y: 4)!, panel: id, space: SceneSize(width: 200, height: 100))
    let opened = editing.beginNote(form, in: initial)
    let draft = try #require(opened)
    draft.form.setText("A", for: .note)
    #expect(try draft.sceneOrigin() == ScenePoint(x: 290, y: 52))
    draft.read(try status(Array(round.panels.reversed()), 7))
    #expect(try draft.sceneOrigin() == ScenePoint(x: 10, y: 52))
    draft.form.setText("AA", for: .note)
    #expect(draft.form.text(for: .width) == "128")
    draft.form.setText("A\n\nB", for: .note)
    _ = editing.go(to: .sheet(.generate()))
    do {
        _ = try editing.applyNote(in: initial)
        Issue.record("Accepted a 208-pixel note on a 100-pixel picture")
    } catch NoteDraft.Failure.field(let error) {
        #expect(error.suggestion == nil)
    }
    let blocked = editing.takeDestination()
    #expect(blocked == nil)
    draft.form.setText("1.", for: .width)
    let gone = try status([round.panels[0]], 8)
    draft.read(gone)
    #expect(draft.needsReview && draft.form.text(for: .width) == "1.")
    #expect(Array(draft.form.text(for: .note).utf8) == [65, 10, 10, 66])
    #expect(throws: NoteDraft.Failure.review) { try editing.applyNote(in: gone) }
    _ = editing.go(to: .allSheets)
    editing.discardNote()
    let destination = editing.takeDestination()
    #expect(destination == .allSheets && !editing.isTyping)
}

@MainActor
@Test("Two competing changes at 8 and 9 retain mine. Publication at 10 releases only the latest destination")
func noteDraftReviewAndNavigation() throws {
    let b = try CommentedBoard("A")
    let panel = try b.picture("A")
    let id = MarkID.generate()
    let sheet = try b.onDisk.sheets[0]
    func record(_ words: String) -> Mark {
        let note = Note(at: MarkPoint(x: 10, y: 4)!, text: NoteText(words)!, size: MarkLength(20)!,
                        width: MarkLength(160)!, color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)
        return Mark(id: id, panel: panel, shape: .note(note))
    }
    func write(_ words: String, _ revision: UInt64) throws {
        let board = Board(revision: Revision(revision), sheets: [sheet.with(marks: [record(words)])], comments: Comments())
        try BoardFile.encode(board).write(to: URL(filePath: b.file), options: .atomic)
    }
    try write("old", 7)
    var status = BoardStatus()
    var editing = BoardEditing()
    _ = status.apply(.success(try readSnapshot(b.url.filePath)))
    editing.read(status)
    let opened = editing.editNote(id, in: status)
    let draft = try #require(opened)
    draft.form.setText("mine", for: .note)
    for (revision, words) in [(8, "disk"), (9, "later")] {
        let commit = try editing.applyNote(in: status)
        guard case .write(let edit) = commit else { Issue.record("Missing note write"); return }
        try write(words, UInt64(revision))
        let done = EditWrite(edit, on: b.url, in: WindowID()).perform()
        guard case .failure = done.outcome else { Issue.record("Overwrote a competing note"); return }
        editing.ended(done.edit, done.outcome, in: status)
        _ = status.apply(.success(try readSnapshot(b.url.filePath)))
        editing.read(status)
        draft.read(status)
        #expect(draft.needsReview && draft.form.text(for: .note) == "mine")
        #expect(throws: NoteDraft.Failure.review) { try editing.applyNote(in: status) }
        #expect(try b.onDisk.revision == Revision(UInt64(revision)))
        #expect(draft.accept(record(words)))
    }
    _ = editing.go(to: .sheet(.generate()))
    let final = try editing.applyNote(in: status)
    guard case .write(let edit) = final else { Issue.record("Missing reviewed write"); return }
    _ = editing.go(to: .allSheets)
    let early = editing.takeDestination()
    #expect(early == nil)
    let done = EditWrite(edit, on: b.url, in: WindowID()).perform()
    _ = try done.outcome.get()
    editing.ended(done.edit, done.outcome, in: status)
    let destination = editing.takeDestination()
    let again = editing.takeDestination()
    #expect(destination == .allSheets && again == nil && editing.note == nil)
    let disk = try b.onDisk
    #expect(disk.revision == Revision(10) && disk.sheets[0].marks == [record("mine")])
}

@MainActor
@Test("A note begun on A at (10,4) and put on the background is written at (10,52) at the first try, also once A is deleted")
func backgroundNoteOutlivesItsPicture() throws {
    let board = try transformBoard([200, 200], height: 100)
    let a = try board.onDisk.panels[0].id
    var status = BoardStatus()
    var editing = BoardEditing()
    _ = status.apply(.success(try readSnapshot(board.url.filePath)))
    let opened = editing.beginNote(
        NoteForm(press: MarkPoint(x: 10, y: 4)!, panel: a, space: SceneSize(width: 200, height: 100)), in: status)
    let draft = try #require(opened)
    draft.form.setText("A", for: .note)
    draft.form.setText("20", for: .size)
    try draft.retarget(to: nil, in: status)
    try #require(try board.edit(at: 7, #"{"op":"deletePanel","panels":["\#(a)"]}"#).status == 0)
    _ = status.apply(.success(try readSnapshot(board.url.filePath)))
    let made = try #require(try draft.apply(in: status)?.to)
    guard case .note(let note) = made.shape else { Issue.record("Not a note"); return }
    #expect(made.panel == nil && note.at == MarkPoint(x: 10, y: 52)!)
}
