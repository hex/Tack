@testable import TackCore
import TackViewer
import Testing

/// Two 200 by 100 pictures at (0,48) and (280,48), with the middle layer at y = 68.
struct MarkSelectionSheet {
    let folder = FileID(device: 1, inode: 1)
    let sheet: BoardSheet
    let l: Mark
    let m: Mark
    let n: Mark

    init() {
        let panels = (0..<2).map { _ in
            Panel(id: .generate(), label: nil,
                  image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
                  size: PixelSize(width: 200, height: 100)!)
        }
        let round = Round(id: .generate(), columns: ColumnCount(2)!, panels: panels)!
        func line(_ y: Double) -> Mark {
            let segment = MarkSegment(from: MarkPoint(x: 150, y: y)!, to: MarkPoint(x: 190, y: y)!)!
            return Mark(id: .generate(), panel: nil, shape: .line(segment, Stroke(width: MarkLength(4)!, color: MarkColor("#ff0000")!)))
        }
        l = line(24)
        m = line(68)
        n = line(72)
        sheet = BoardSheet(id: .initial, name: .initial, rounds: [round], marks: [l, m, n])
    }
}

@Test("A mark gone at 8 clears the canvas. Objects picks the old row behind it, then in front, never a new row")
func markSelectionAcrossReads() {
    let x = MarkSelectionSheet()
    let p = Mark(id: .generate(), panel: nil, shape: x.m.shape)
    let seven = Board(revision: Revision(7), sheets: [x.sheet], comments: Comments())
    let eight = Board(revision: Revision(8), sheets: [x.sheet.with(marks: [x.l, x.n, p])], comments: Comments())
    var canvas = BoardSelection()
    canvas.read(seven.sheets[0], in: x.folder)
    canvas.selectAll()
    canvas.select(mark: x.m.id)
    let kept = canvas.kept
    #expect(canvas.mark == x.m.id && canvas.pictures.isEmpty && canvas.lead == nil && !canvas.isEmpty)
    #expect(canvas.isStill(kept) && kept.mark == x.m.id)
    #expect(canvas.summary == MarkList(x.sheet, selected: x.m.id).rows[1].accessibilityLabel)
    var objects = canvas
    var front = canvas
    canvas.read(eight.sheets[0], in: x.folder)
    #expect(canvas.isEmpty)
    canvas.restore(kept)
    #expect(canvas.mark == nil && canvas.isStill(kept))
    objects.read(eight.sheets[0], in: x.folder, objects: true)
    #expect(objects.mark == x.l.id)
    front.read(x.sheet.with(marks: [x.n, p]), in: x.folder, objects: true)
    #expect(front.mark == x.n.id)
    let y = BoardSheet(id: .generate(), name: .initial, rounds: x.sheet.rounds, marks: x.sheet.marks)
    objects.read(y, in: x.folder, objects: true)
    objects.restore(kept)
    #expect(objects.isEmpty)
    front.read(x.sheet, in: FileID(device: 1, inode: 2), objects: true)
    front.restore(kept)
    #expect(front.isEmpty)
}

@Test("Down from layer 2 focuses 3 without editing. Only Space selects it, and canvas Select All replaces it")
func markListKeys() {
    let x = MarkSelectionSheet()
    var selection = BoardSelection()
    selection.read(x.sheet, in: x.folder)
    selection.select(mark: x.m.id)
    let list = MarkList(x.sheet, selected: selection.mark)
    func key(_ key: BoardKey, _ holder: MarkKeys.Holder) -> MarkKeys.Action {
        MarkKeys.action(for: key, holder: holder, selected: selection.mark)
    }
    #expect(key(.arrow(.down, extending: false), .objects(list, focus: x.m.id)) == .focus(x.l.id))
    #expect(key(.delete, .objects(list, focus: x.l.id)) == .ignore)
    #expect(key(.space, .objects(list, focus: x.l.id)) == .select(x.l.id))
    selection.select(mark: x.l.id)
    #expect(key(.delete, .objects(list, focus: x.l.id)) == .delete(x.l.id))
    #expect(key(.return, .board(.canvas)) == .edit(x.l.id))
    #expect(key(.escape, .board(.canvas)) == .clear)
    #expect(key(.arrow(.right, extending: false), .board(.canvas)) == .nudge(x.l.id, .right))
    #expect(key(.delete, .board(.text)) == .pass)
    #expect(key(.undo, .board(.canvas)) == .pass)
    #expect(key(.moveToSheet, .board(.other)) == .ignore)
    #expect(key(.repackRound, .board(.canvas)) == .ignore)
    #expect(key(.selectAll, .board(.canvas)) == .pass)
    selection.selectAll()
    #expect(selection.pictures.count == 2 && selection.mark == nil)
}
