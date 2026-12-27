import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

private final class HandBoard {
    let root: TemporaryFolder
    let folder: BoardFolder
    let id: FileID
    var editing = BoardEditing()
    var status = BoardStatus()
    var sheet: BoardSheet { status.shownSheet! }

    init() throws {
        let root = try TemporaryFolder()
        self.root = root
        try writeImage(root.path("a.png"), width: 200, height: 100)
        try #require(try tack("new", "b.tack", in: root).status == 0)
        try #require(try tack("add", "b.tack", "a.png", in: root).status == 0)
        let seen = try readSnapshot(root.path("b.tack"))
        folder = seen.folder
        id = seen.folderID
        try put(seen.board.sheets[0], at: 7)
        try read()
    }

    func put(_ sheet: BoardSheet, at revision: UInt64) throws {
        let board = Board(revision: Revision(revision), sheets: [sheet], comments: Comments())
        try BoardFile.encode(board).write(to: URL(filePath: folder.boardFile), options: .atomic)
    }

    func read() throws {
        _ = status.apply(.success(try readSnapshot(folder.path)))
        editing.read(status)
    }

    func perform(_ commit: BoardEditing.Commit, readFirst: Bool = false) throws -> CompletedEdit {
        guard case .write(let edit) = commit else {
            throw TackError.boardNotFound(path: "expected a write, got \(commit)")
        }
        let done = EditWrite(edit, on: URL(filePath: folder.path), in: WindowID()).perform()
        if readFirst { try read() }
        editing.ended(done.edit, done.outcome, in: status)
        if !readFirst { try read() }
        return done
    }

    func step(_ step: HistoryStep) throws -> CompletedEdit {
        try perform(editing.step(step, in: status))
    }
}

private func line(_ x: Double, _ y: Double) -> MarkShape {
    let segment = MarkSegment(from: MarkPoint(x: 10, y: 20)!, to: MarkPoint(x: x, y: y)!)!
    return .line(segment, Stroke(width: MarkDefaults.strokeWidth, color: MarkDefaults.strokeColor))
}

@Test("A watcher-first stroke at 8 survives an agent mark at 9, Undo at 10 and Redo at 11 in the same layer")
func handMarkOrder() throws {
    let b = try HandBoard()
    let panel = b.sheet.rounds[0].panels[0].id
    let change = try #require(MarkChange(adding: line(200, 100), to: panel, on: b.sheet))
    let selected = BoardSelection.Kept(.picture(panel))
    let added = try b.perform(b.editing.mark(change, in: b.id, before: selected), readFirst: true)
    _ = try added.outcome.get()
    let m = try #require(b.sheet.marks.first)
    #expect(m.panel == panel && m.shape == line(200, 100) && b.status.board?.revision == Revision(8))
    let op: [String: Any] = ["op": "create", "id": markN, "on": "board", "type": "line", "from": [1, 2], "to": [3, 4]]
    try mark("b.tack", revision: 8, [op], in: b.root)
    try b.read()
    let n = try #require(b.sheet.marks.last)
    #expect(n.id.rawValue == markN && b.status.board?.revision == Revision(9))
    let undo = try b.step(.undo)
    _ = try undo.outcome.get()
    #expect(undo.edit.selects == selected && b.sheet.marks == [n] && b.status.board?.revision == Revision(10))
    let redo = try b.step(.redo)
    _ = try redo.outcome.get()
    #expect(redo.edit.selects == BoardSelection.Kept() && b.sheet.marks == [m, n] && b.status.board?.revision == Revision(11))
    let stale = try JSONSerialization.data(withJSONObject: ["revision": 7, "ops": [op]])
    try stale.write(to: URL(filePath: b.root.path("stale.json")))
    let refused = try tack("mark", "b.tack", "stale.json", in: b.root)
    #expect(refused.stderr.contains("revision-conflict"))

    let replacement = Mark(id: m.id, panel: panel, shape: line(30, 40))
    #expect(MarkChange(from: m, to: m, on: b.sheet) == nil)
    let edit = try #require(MarkChange(from: m, to: replacement, on: b.sheet))
    _ = try b.perform(b.editing.mark(edit, in: b.id)).outcome.get()
    #expect(b.sheet.marks == [replacement, n])
    try mark("b.tack", revision: 12, [["op": "delete", "id": m.id.rawValue]], in: b.root)
    let top = try #require(b.editing.history.next(.undo))
    let conflict = try b.step(.undo)
    guard case .failure(let reason) = conflict.outcome else {
        Issue.record("Undid a missing mark")
        return
    }
    #expect(conflict.edit.news(of: reason).offers == [.cancel, .skip(.undo, top)])
    #expect(b.editing.history.next(.undo) == top && b.sheet.marks == [n] && b.status.board?.revision == Revision(13))
}

@Test("Undo captures the 200 by 148 extent earned after the line was drawn and Redo restores the same line")
func handMarkExtent() throws {
    let b = try HandBoard()
    let change = try #require(MarkChange(adding: line(190, 140), to: nil, on: b.sheet))
    _ = try b.perform(b.editing.mark(change, in: b.id)).outcome.get()
    let m = try #require(b.sheet.marks.first)
    #expect(m.panel == nil && b.sheet.minimumSize == .zero)
    let pieces = try #require(SheetPieces([b.sheet.rounds[0].panels[0].id], of: b.sheet))
    _ = try b.folder.delete(pieces, isConfirmed: true, in: b.id)
    try b.read()
    let extent = SheetSize(width: 200, height: 148)!
    #expect(b.sheet.minimumSize == extent && b.status.board?.revision == Revision(9))
    _ = try b.step(.undo).outcome.get()
    #expect(BoardLayout(b.sheet).isEmpty && b.sheet.minimumSize == .zero && b.status.board?.revision == Revision(10))
    _ = try b.step(.redo).outcome.get()
    #expect(b.sheet.marks == [m] && b.sheet.minimumSize == extent && b.status.board?.revision == Revision(11))
}

@Test("A note whose box reaches past the edge of its picture comes back by Undo as the board had it")
func handNoteComesBack() throws {
    let b = try HandBoard()
    let note = Mark(id: .generate(), panel: b.sheet.rounds[0].panels[0].id, shape: .note(Note(
        at: MarkPoint(x: 180, y: 90)!, text: NoteText("AA")!, size: MarkLength(40)!, width: MarkLength(128)!,
        color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)))
    try b.put(b.sheet.with(marks: [note]), at: 8)
    try b.read()
    let removal = try #require(MarkChange(from: note, to: nil, on: b.sheet))
    _ = try b.perform(b.editing.mark(removal, in: b.id)).outcome.get()
    #expect(b.sheet.marks == [] && b.status.board?.revision == Revision(9))
    _ = try b.step(.undo).outcome.get()
    #expect(b.sheet.marks == [note] && b.status.board?.revision == Revision(10))
}

@Test("A different folder, sheet, picture, image or size and a point beyond the edge leave the file and history alone")
func refusedHandMarks() throws {
    let b = try HandBoard()
    let sheet = b.sheet, round = sheet.rounds[0], panel = round.panels[0]
    let change = try #require(MarkChange(adding: line(30, 40), to: panel.id, on: sheet))
    func refuse(_ request: MarkChange, in folder: FileID) throws {
        let bytes = try fileBytes(b.folder.boardFile)
        let result = try b.perform(b.editing.mark(request, in: folder))
        guard case .failure = result.outcome else {
            Issue.record("Wrote a refused mark")
            return
        }
        #expect(try fileBytes(b.folder.boardFile) == bytes)
        #expect(b.editing.history.next(.undo) == nil)
    }
    try refuse(change, in: FileID(device: 0, inode: 0))
    let outside = try #require(MarkChange(adding: line(201, 100), to: panel.id, on: sheet))
    try refuse(outside, in: b.id)
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    var revision: UInt64 = 8
    for other in [
        Panel(id: .generate(), label: nil, image: panel.image, size: panel.size),
        Panel(id: panel.id, label: nil, image: image, size: panel.size),
        Panel(id: panel.id, label: nil, image: panel.image, size: PixelSize(width: 201, height: 100)!),
    ] {
        try b.put(sheet.with(rounds: [Round(id: round.id, columns: round.columns, panels: [other])!]), at: revision)
        revision += 1
        try refuse(change, in: b.id)
    }
    // The same target moved to the right while the stroke was in flight.
    let first = Panel(id: .generate(), label: nil, image: panel.image, size: panel.size)
    let moved = Round(id: round.id, columns: ColumnCount(2)!, panels: [first, panel])!
    try b.put(sheet.with(rounds: [moved]), at: revision)
    try refuse(change, in: b.id)
    try b.put(BoardSheet(id: .generate(), name: .initial, rounds: [round], marks: []), at: revision + 1)
    try refuse(change, in: b.id)
}

@Test("A folder moved after the stroke was checked keeps its exact bytes")
func handMarkFolderMoved() throws {
    let b = try HandBoard()
    let bytes = try fileBytes(b.folder.boardFile)
    let change = try #require(MarkChange(adding: line(190, 140), to: nil, on: b.sheet))
    do throws(TackError) {
        _ = try b.folder.makeMark(change, in: b.id, isHistory: false) { _ in
            do {
                try FileManager.default.moveItem(atPath: b.folder.path, toPath: b.root.path("moved.tack"))
            } catch {
                Issue.record(error)
            }
        }
        Issue.record("Wrote to a folder that left the board path")
    } catch {
        #expect(error == TackError.boardNotFound(path: b.folder.path))
    }
    #expect(try fileBytes(b.root.path("moved.tack/board.json")) == bytes)
}
