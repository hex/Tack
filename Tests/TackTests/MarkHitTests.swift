@testable import TackCore
import Testing

private let layout: BoardLayout = {
    let panels = (0..<2).map { _ in
        Panel(id: .generate(), label: "A",
              image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
              size: PixelSize(width: 200, height: 100)!)
    }
    return BoardLayout(rounds: [Round(id: .generate(), columns: ColumnCount(2)!, panels: panels)!])
}()

private func point(_ x: Double, _ y: Double) -> MarkPoint {
    MarkPoint(x: x, y: y)!
}

private func stroke(_ width: Double) -> Stroke {
    Stroke(width: MarkLength(width)!, color: MarkColor("#ff0000")!)
}

private func mark(_ shape: MarkShape, on panel: PanelID? = nil) -> Mark {
    Mark(id: .generate(), panel: panel, shape: shape)
}

private func hit(_ marks: [Mark], _ x: Double, _ y: Double, scale: Double = 1, backing: Double = 1) -> MarkID? {
    MarkHit.at(ScenePoint(x: x, y: y), marks: marks, layout: layout, scale: scale, backingScale: backing)
}

@Test("A background line beats the band and reaches three view points beyond its ink in the gutter")
func markHitAcrossGutter() {
    let line = mark(.line(MarkSegment(from: point(20, 24), to: point(260, 24))!, stroke(4)))
    #expect(hit([line], 170, 24) == line.id)
    #expect(hit([line], 240, 28) == line.id)
    #expect(hit([line], 240, 29) == line.id)
    #expect(hit([line], 240, 30) == nil)
    #expect(hit([line], 240, 28, scale: 4, backing: 2) == nil)
    #expect(hit([line], 240, 30, scale: 1, backing: 2) == line.id)
}

@Test("Direct ink beats a nearer layer, then the last painted mark wins ties")
func markHitOrder() {
    let first = mark(.line(MarkSegment(from: point(150, 68), to: point(190, 68))!, stroke(4)))
    let second = mark(.line(MarkSegment(from: point(150, 72), to: point(190, 72))!, stroke(4)))
    let copy = mark(first.shape)
    #expect(hit([first, second], 170, 68) == first.id)
    #expect(hit([first, copy], 170, 68) == copy.id)
    #expect(hit([first, copy], 170, 72) == copy.id)
    #expect(hit([first, second], 170, 80) == nil)
}

@Test("A picture clips both the end cap and the tolerance, even for ink wholly outside")
func markHitClip() {
    let panel = layout.placements[1].panel.id
    let edge = mark(.line(MarkSegment(from: point(0, 20), to: point(50, 20))!, stroke(4)), on: panel)
    #expect(hit([edge], 280, 68) == edge.id)
    #expect(hit([edge], 279, 68) == nil)
    #expect(hit([edge], 276, 68) == nil)
    let outside = mark(.line(MarkSegment(from: point(-3, 10), to: point(-3, 30))!, stroke(4)), on: panel)
    #expect(hit([outside], 281, 68) == nil)
}

@Test("Hollow centres and the space between round dash caps pass through")
func markHitGaps() {
    let box = MarkBox(from: point(20, 20), to: point(180, 100))!
    for shape in [MarkShape.rect(box, stroke(4)), .circle(box, stroke(4))] {
        let outline = mark(shape)
        #expect(hit([outline], 100, 60) == nil)
        #expect(hit([outline], 100, 20) == outline.id)
    }
    // Width 10 paints 20…60 then 80…120. The caps reach 65 and 75.
    let dash = mark(.dashed(MarkSegment(from: point(20, 60), to: point(180, 60))!, stroke(10)))
    #expect(hit([dash], 67, 60) == dash.id)
    #expect(hit([dash], 70, 60) == nil)
}

@Test("A filled arrowhead, a round pen join and the blank part of a note all take direct hits")
func markHitFilledInk() {
    let behind = mark(.line(MarkSegment(from: point(10, 58), to: point(190, 58))!, stroke(10)))
    let arrow = mark(.arrow(MarkSegment(from: point(20, 50), to: point(180, 50))!, stroke(10)))
    #expect(hit([behind, arrow], 142, 58) == arrow.id)
    let pen = mark(.pen(MarkPath([point(20, 55), point(100, 55), point(100, 20)])!, stroke(10)))
    #expect(hit([behind, pen], 103, 58) == pen.id)
    let note = mark(.note(Note(at: point(20, 40), text: NoteText("A")!, size: MarkLength(10)!,
                               width: MarkLength(100)!, color: stroke(4).color, fill: stroke(4).color)))
    #expect(hit([behind, note], 110, 58) == note.id)
    #expect(hit([note], 110, 68) == nil)
}

@Test("Two thousand distant marks cost no paths or text layouts")
func markHitDistantWork() {
    let note = Note(at: point(10, 10), text: NoteText("A")!, size: MarkLength(10)!,
                    width: MarkLength(100)!, color: stroke(4).color, fill: stroke(4).color)
    let marks = (0..<1000).flatMap { _ in
        [mark(.note(note)), mark(.line(MarkSegment(from: point(10, 10), to: point(100, 10))!, stroke(4)))]
    }
    var work = MarkWork()
    let found = MarkHit.at(ScenePoint(x: 50, y: 140), marks: marks, layout: layout, scale: 1, backingScale: 1, work: &work)
    #expect(found == nil)
    #expect(work == MarkWork())
}
