@testable import TackCore
import Testing

private let extent = SheetSize(width: 200, height: 148)!

private func sheet(_ marks: [Mark]) -> BoardSheet {
    BoardSheet(id: .initial, name: .initial, rounds: [], marks: marks, minimumSize: extent)
}

private func board(_ sheet: BoardSheet, others: [BoardSheet] = []) -> Board {
    Board(revision: Revision(7), sheets: [sheet] + others, comments: Comments())
}

private func arrow(_ width: Double, id: MarkID = .generate(), panel: PanelID? = nil) -> Mark {
    let line = MarkSegment(from: MarkPoint(x: 10, y: 20)!, to: MarkPoint(x: 60, y: 20)!)!
    let stroke = Stroke(width: MarkLength(width)!, color: MarkColor("#ff0000")!)
    return Mark(id: id, panel: panel, shape: .arrow(line, stroke))
}

private func note(_ text: String, id: MarkID = .generate()) -> Mark {
    Mark(id: id, panel: nil, shape: .note(Note(
        at: MarkPoint(x: 0, y: 0)!, text: NoteText(text)!, size: MarkLength(40)!, width: MarkLength(104)!,
        color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)))
}

@Test("A narrower arrow stays under the other arrow. Undo keeps a later append and Redo refuses a changed arrow")
func replaceMarkInPlace() throws {
    let m = arrow(10), n = arrow(10), p = arrow(10)
    let narrow = arrow(3, id: m.id)
    let initial = sheet([m, n])
    let change = try #require(MarkChange(from: m, to: narrow, on: initial))
    let changed = try #require(change.made(on: board(initial)))
    #expect(changed.marks == [narrow, n])
    let later = board(changed.with(marks: [narrow, n, p]))
    #expect(change.isMade(on: later))
    let undone = try #require(change.reversed.made(on: later))
    #expect(undone.marks == [m, n, p])
    let remote = board(undone.with(marks: [arrow(5, id: m.id), n, p]))
    #expect(change.made(on: remote) == nil)
    #expect(!change.isMade(on: remote))
}

@Test("Undo restores a deleted mark between surviving neighbours in order and before later appends")
func restoreMarkLayer() throws {
    let l = arrow(1), m = arrow(2), n = arrow(3), p = arrow(4)
    let initial = sheet([l, m, n])
    let remove = try #require(MarkChange(from: m, to: nil, on: initial))
    let left = try #require(remove.made(on: board(initial)))
    #expect(left.marks == [l, n])
    let restore = remove.reversed
    #expect(restore.made(on: board(sheet([l, n, p])))?.marks == [l, m, n, p])
    #expect(restore.made(on: board(sheet([n, p]))) == nil)
    #expect(restore.made(on: board(sheet([n, l]))) == nil)
    let other = BoardSheet(id: .generate(), name: SheetName("Other")!, rounds: [], marks: [m], minimumSize: extent)
    #expect(restore.made(on: board(left, others: [other])) == nil)
}

@Test("Two spellings of the same letter differ for a replacement and a deletion")
func exactMarkWords() throws {
    let m = note("é")
    let other = note("e\u{301}", id: m.id)
    let original = sheet([m])
    let change = try #require(MarkChange(from: m, to: other, on: original))
    let remove = try #require(MarkChange(from: m, to: nil, on: original))
    let changed = try #require(change.made(on: board(original)))
    #expect(changed.marks[0].isExactly(other))
    #expect(!change.isMade(on: board(original)))
    #expect(remove.made(on: board(changed)) == nil)
}

@Test("The last background note takes its room with it. Undo restores each side without shrinking newer work")
func restoreMarkExtent() throws {
    let m = note("A")
    let original = sheet([m])
    let remove = try #require(MarkChange(from: m, to: nil, on: original))
    let empty = try #require(remove.made(on: board(original)))
    #expect(BoardLayout(empty).isEmpty)
    #expect(empty.minimumSize == .zero)
    let restored = try #require(remove.reversed.made(on: board(empty)))
    #expect(restored.marks == [m])
    #expect(restored.minimumSize == extent)
    #expect(remove.made(on: board(restored))?.minimumSize == .zero)
    let later = empty.with(marks: [arrow(4)], minimumSize: SheetSize(width: 300, height: 100)!)
    let combined = try #require(remove.reversed.made(on: board(later)))
    #expect(combined.minimumSize == SheetSize(width: 300, height: 148))
    #expect(combined.marks == [m] + later.marks)
}

@Test("Redo inserts before later work and follows the picture through renaming but refuses another image or size")
func markCreationTarget() throws {
    let panel = PanelID.generate()
    let round = RoundID.generate()
    func target(_ label: String, digest: String = "a", width: Int = 200) -> BoardSheet {
        let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: digest, count: 64))!, fileExtension: "png")!
        let picture = Panel(id: panel, label: label, image: image, size: PixelSize(width: width, height: 100)!)
        return sheet([]).with(rounds: [Round(id: round, columns: ColumnCount(1)!, panels: [picture])!])
    }
    let m = arrow(10, panel: panel), p = arrow(3)
    let add = try #require(MarkChange(from: nil, to: m, on: target("A")))
    let later = target("B").with(marks: [p])
    #expect(add.made(on: board(later))?.marks == [m, p])
    #expect(add.made(on: board(sheet([]))) == nil)
    #expect(add.made(on: board(target("A", digest: "b"))) == nil)
    #expect(add.made(on: board(target("A", width: 201))) == nil)
    let move = try #require(MarkChange(from: p, to: arrow(3, id: p.id, panel: panel), on: later))
    #expect(move.made(on: board(target("B", digest: "b").with(marks: [p]))) == nil)
}
