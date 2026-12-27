import CoreGraphics
@testable import TackCore
@testable import TackViewer
import Testing

private func inkPanel(_ transform: PictureTransform, x: Int) throws -> Panel {
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let position = try SheetPosition(x: x, y: 20, image: transform.displayed, band: 48)
    return Panel(id: .generate(), label: nil, image: image, size: transform.source, position: position, transform: transform)
}

private func inkLayout(_ panels: [Panel]) -> BoardLayout {
    BoardLayout(rounds: [Round(id: .generate(), columns: ColumnCount(panels.count)!, panels: panels)!])
}

private func inkLine(_ panel: Panel, y: Double) -> Mark {
    let segment = MarkSegment(from: MarkPoint(x: 1, y: y)!, to: MarkPoint(x: 5, y: y)!)!
    let stroke = Stroke(width: MarkLength(1)!, color: MarkColor("#ff0000")!)
    return Mark(id: .generate(), panel: panel.id, shape: .line(segment, stroke))
}

@Test("A covering picture masks painted ink and its tolerance, even with a blank band")
func coveredInkPaintAndHit() throws -> Void {
    let original = try PictureTransform(source: PixelSize(width: 6, height: 4)!)
    let a = try inkPanel(original, x: 10)
    let line = inkLine(a, y: 1.5)
    let point = ScenePoint(x: 12, y: 69.5)
    for x in [10, 30] {
        let layout = inkLayout([a, try inkPanel(original, x: x)])
        let hit = MarkHit.at(point, marks: [line], layout: layout, scale: 1, backingScale: 1)
        #expect(hit == (x == 10 ? nil : line.id))
        let context = try #require(canvasContext(data: nil, width: 40, height: 72))
        context.clear(CGRect(x: 0, y: 0, width: 40, height: 72))
        let painter = try MarkPainter(marks: [line], layout: layout, origin: ScenePoint(x: 0, y: 0),
                                      scale: 1, width: 40, height: 72)
        painter.draw(into: context)
        let data = try #require(context.data)
        #expect(data.load(fromByteOffset: (69 * 40 + 12) * 4 + 3, as: UInt8.self) == (x == 10 ? 0 : 255))
    }
    let partial = inkLayout([a, try inkPanel(original, x: 13)])
    #expect(MarkHit.at(ScenePoint(x: 13, y: 69.5), marks: [line], layout: partial, scale: 1, backingScale: 1) == nil)
    #expect(MarkHit.at(point, marks: [line, inkLine(a, y: 3)], layout: partial, scale: 1, backingScale: 1) == line.id)
}

@Test("A turned line follows its crop. Tolerance is three view points inside the image")
func turnedInk() throws -> Void {
    let pose = try PictureTransform(source: PixelSize(width: 6, height: 4)!,
                                    crop: .init(x: 1, y: 1, width: 4, height: 2), flipX: true, quarterTurns: 1, scale: 2)
    let panel = try inkPanel(pose, x: 10)
    let line = inkLine(panel, y: 1.5)
    let layout = inkLayout([panel])
    func press(_ x: Double) -> MarkID? {
        MarkHit.at(ScenePoint(x: x, y: 75), marks: [line], layout: layout, scale: 4, backingScale: 2)
    }
    #expect(press(13) == line.id)
    #expect(press(10.5) == line.id)
    #expect(press(10.4) == nil)
    #expect(press(14) == nil)
    // The mirror puts the native left end at the right, and the turn to the right puts that at the bottom.
    let segment = MarkSegment(from: MarkPoint(x: 1, y: 1.5)!, to: MarkPoint(x: 2, y: 1.5)!)!
    let short = Mark(id: .generate(), panel: panel.id, shape: .line(segment, Stroke(width: MarkLength(1)!, color: MarkColor("#ff0000")!)))
    #expect(MarkHit.at(ScenePoint(x: 13, y: 75), marks: [short], layout: layout, scale: 4, backingScale: 2) == short.id)
    #expect(MarkHit.at(ScenePoint(x: 13, y: 70), marks: [short], layout: layout, scale: 4, backingScale: 2) == nil)
}

@Test("A turned note stays upright, with 90 of 120 pixels exposed until reset")
func turnedInkNote() throws -> Void {
    let original = try PictureTransform(source: PixelSize(width: 300, height: 200)!)
    let note = Note(at: MarkPoint(x: 20, y: 0)!, text: NoteText("A")!, size: MarkLength(25)!,
                    width: MarkLength(120)!, color: MarkColor("#000000")!, fill: MarkColor("#ffffff")!)
    for pose in [original.turnedRight(), original] {
        let panel = try inkPanel(pose, x: 10)
        let layout = inkLayout([panel])
        let mark = Mark(id: .generate(), panel: panel.id, shape: .note(note))
        let space = MarkSpaceInContext(mark: mark.id, placement: layout.placements[0], region: nil,
                                       origin: ScenePoint(x: 10, y: 68), scale: 1)
        let box = NoteLayout(note, lines: NoteLines(note), in: space).box
        let turned = pose.quarterTurns == 1
        #expect(box == CGRect(x: turned ? 110 : 20, y: turned ? 50 : 0, width: 120, height: 60))
        let clip = try #require(space.clip)
        #expect(box.intersection(clip).width == (turned ? 90 : 120))
        let point = ScenePoint(x: 10 + box.minX + 105, y: 68 + box.midY)
        let hit = MarkHit.at(point, marks: [mark], layout: layout, scale: 1, backingScale: 1)
        #expect(hit == (turned ? nil : mark.id))
    }
}

@Test("What is drawn over a turned picture lies where the mark will be painted, and ends where the picture does")
func previewOnTurnedPicture() throws -> Void {
    func drawn(_ panel: Panel) -> DrawnBoard {
        DrawnBoard(
            layout: inkLayout([panel]), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
            viewport: Viewport(size: ViewSize(width: 400, height: 400), backingScale: 1))
    }
    let pose = try PictureTransform(source: PixelSize(width: 6, height: 4)!,
                                    crop: .init(x: 1, y: 1, width: 4, height: 2), flipX: true, quarterTurns: 1, scale: 2)
    let picture = try inkPanel(pose, x: 10)
    // Down in the image is to the left on the sheet: from (13, 75) to (11, 75), one pixel thick.
    let down = MarkSegment(from: MarkPoint(x: 1.5, y: 1.5)!, to: MarkPoint(x: 1.5, y: 2.5)!)!
    let stroke = Stroke(width: MarkLength(0.5)!, color: MarkColor("#ff0000")!)
    let line = try #require(drawn(picture).ink(of: .init(shape: .line(down, stroke), panel: picture.id)))
    #expect(line.path.boundingBoxOfPath.insetBy(dx: line.width.map { -$0 / 2 } ?? 0, dy: line.width.map { -$0 / 2 } ?? 0)
        .isWithinHundredth(of: CGRect(x: 10.5, y: 74.5, width: 3, height: 1)))
    #expect(line.clip == CGRect(x: 10, y: 68, width: 4, height: 8))

    let turned = try inkPanel(PictureTransform(source: PixelSize(width: 300, height: 200)!).turnedRight(), x: 10)
    let words = Note(at: MarkPoint(x: 20, y: 0)!, text: NoteText("A")!, size: MarkLength(25)!,
                     width: MarkLength(120)!, color: MarkColor("#000000")!, fill: MarkColor("#ffffff")!)
    let note = try #require(drawn(turned).ink(of: SetNote(words), on: turned.id))
    #expect(note.box == CGRect(x: 120, y: 118, width: 120, height: 60))
    #expect(note.clip == CGRect(x: 120, y: 118, width: 90, height: 60))
}

private extension CGRect {
    func isWithinHundredth(of other: CGRect) -> Bool {
        abs(minX - other.minX) < 0.01 && abs(minY - other.minY) < 0.01 && abs(maxX - other.maxX) < 0.01 && abs(maxY - other.maxY) < 0.01
    }
}
