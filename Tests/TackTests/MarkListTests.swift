@testable import TackCore
import TackViewer
import Testing

@Test("Objects read front to back, distinguish two Ambers and follow the surviving neighbours")
func markListRows() throws {
    let panels = (0..<2).map { _ in
        Panel(id: .generate(), label: "Amber",
              image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
              size: PixelSize(width: 200, height: 100)!)
    }
    let round = Round(id: .generate(), columns: ColumnCount(2)!, panels: panels)!
    let stroke = Stroke(width: MarkLength(4)!, color: MarkColor("#ff0000")!)
    let a = MarkPoint(x: 10, y: 20)!, b = MarkPoint(x: 60, y: 20)!
    let arrow = Mark(id: .generate(), panel: panels[0].id, shape: .arrow(MarkSegment(from: a, to: b)!, stroke))
    let note = Mark(id: .generate(), panel: nil, shape: .note(Note(
        at: a, text: NoteText("\nFirst line\nSecond line")!, size: MarkLength(10)!, width: MarkLength(128)!,
        color: MarkDefaults.noteColor, fill: MarkDefaults.noteFill)))
    let pen = Mark(id: .generate(), panel: panels[1].id, shape: .pen(MarkPath([a, b])!, stroke))
    let sheet = BoardSheet(id: .initial, name: .initial, rounds: [round], marks: [arrow, note, pen])
    let list = MarkList(sheet, selected: note.id)
    #expect(list.rows.map(\.id) == [pen.id, note.id, arrow.id])
    #expect(list.rows.map(\.layer) == [1, 2, 3])
    #expect(list.rows[1].detail == "First line")
    #expect(list.rows.map(\.accessibilityLabel) == [
        "Pen, layer 1, Picture 2 · Amber, 2 points, Start X 10, Start Y 20, End X 60, End Y 20",
        "Note, layer 2, Background, \nFirst line\nSecond line, selected",
        "Arrow, layer 3, Picture 1 · Amber, Start X 10, Start Y 20, End X 60, End Y 20",
    ])
    #expect(list.next(from: nil, toward: .down) == pen.id)
    #expect(list.next(from: pen.id, toward: .up) == pen.id)
    #expect(list.next(from: note.id, toward: .up) == pen.id)
    #expect(list.next(from: note.id, toward: .down) == arrow.id)
    #expect(list.next(from: arrow.id, toward: .down) == arrow.id)
    #expect(list.selection(in: MarkList(sheet.with(marks: [arrow, pen]))) == arrow.id)
    #expect(list.selection(in: MarkList(sheet.with(marks: [pen]))) == pen.id)
    #expect(list.selection(in: MarkList(sheet.with(marks: []))) == nil)
}
