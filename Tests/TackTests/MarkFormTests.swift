import TackCore
import TackViewer
import Testing

private let space = SceneSize(width: 200, height: 100)
private let red = Stroke(width: MarkLength(10)!, color: MarkColor("#ff3b30")!)

private func rectangle() -> MarkForm {
    var form = MarkForm(tool: .rectangle, panel: nil, size: space, stroke: red)
    form.setText("40", for: .startX)
    form.setText("30", for: .startY)
    form.setText("10", for: .endX)
    form.setText("5", for: .endY)
    return form
}

@Test("A rectangle typed backwards matches the drag and a flat one names the end coordinate")
func typedRectangleMatchesDrag() throws {
    let board = DrawnBoard(
        layout: BoardLayout(rounds: [], atLeast: SheetSize(width: 200, height: 100)!),
        projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
        viewport: Viewport(size: ViewSize(width: 300, height: 200), backingScale: 1))
    var drag = try MarkMapping(at: ViewPoint(x: 40, y: 30), in: board, tool: .rectangle, target: .background)
    var following = MarkForm(mapping: drag, size: space, stroke: red)
    try drag.move(to: ViewPoint(x: 10, y: 5), in: board)
    following.follow(drag)
    var form = rectangle()
    #expect(form.fields.map(\.name) == ["Start X", "Start Y", "End X", "End Y", "Width", "Colour"])
    let drawn = try drag.end(with: red)
    let typed = try form.apply()
    let shown = try following.apply()
    #expect(typed == drawn.shape && shown == typed)
    form.setText("10", for: .startX)
    form.setText("0", for: .width)
    #expect(throws: MarkFormError(field: .endX, message: "Give the shape both width and height.")) { try form.apply() }
}

@Test("Colour takes six digits with or without a hash, keeping a failed attempt for correction")
func strokeColourText() throws {
    var form = rectangle()
    for text in ["#ABCDEF", "abcdef"] {
        form.setText(text, for: .colour)
        guard case .rect(_, let stroke) = try form.apply() else {
            Issue.record("Expected a rectangle")
            return
        }
        #expect(stroke.color.rawValue == "#abcdef")
        #expect(form.text(for: .colour) == "#abcdef")
    }
    form.setText("#abc", for: .colour)
    #expect(throws: MarkFormError(field: .colour, message: "Colour must have six hex digits, with or without #.")) {
        try form.apply()
    }
    #expect(form.text(for: .colour) == "#abc")
}

@Test("A comma is a decimal separator, the far edge fits and the first bad field wins")
func strokeDecimalEdges() throws {
    var form = rectangle()
    form.setText("200,5", for: .endX)
    form.setText("1e2", for: .width)
    #expect(throws: MarkFormError(field: .endX, message: "End X must be from 0 to 200.")) { try form.apply() }
    #expect(form.text(for: .endX) == "200,5")
    form.setText("200", for: .endX)
    for bad in ["1e2", "1,000.5", "nan", "-1", "0"] {
        form.setText(bad, for: .width)
        #expect(throws: MarkFormError(field: .width, message: "Width must be a positive number.")) { try form.apply() }
    }
    form.setText(" +200,5 ", for: .width)
    form.setText("0.0000001", for: .startY)
    guard case .rect(let box, let stroke) = try form.apply() else {
        Issue.record("Expected a rectangle")
        return
    }
    #expect(box.to.x == 200 && stroke.width.value == 200.5)
    #expect(form.text(for: .width) == "200.5")
    #expect(form.text(for: .startY) == "0.0000001")
}

@Test("A pen origin moves the path as one and a refused translation moves no point")
func penOriginKeepsPointsTogether() throws {
    let panel = PanelID.generate()
    let path = MarkPath([MarkPoint(x: 10, y: 10)!, MarkPoint(x: 20, y: 30)!])!
    var form = try MarkForm(shape: .pen(path, red), panel: panel, size: space)
    #expect(form.fields.map(\.name) == ["Origin X", "Origin Y", "Point 1 X", "Point 1 Y", "Point 2 X", "Point 2 Y", "Width", "Colour"])
    form.setText("15", for: .originX)
    let moved = try form.apply()
    #expect(moved == .pen(MarkPath([MarkPoint(x: 15, y: 10)!, MarkPoint(x: 25, y: 30)!])!, red))
    form.setText("191", for: .originX)
    #expect(throws: MarkFormError(field: .originX, message: "Origin X must be from 0 to 190.")) { try form.apply() }
    #expect(form.text(for: .originX) == "191")
    #expect(form.text(for: .pointX(1)) == "15" && form.text(for: .pointX(2)) == "25")
    form.addPoint()
    #expect(form.text(for: .pointX(3)) == "25" && form.text(for: .pointY(3)) == "30")
    #expect(form.panel == panel)
}

@Test("Only creation changes the remembered style of that tool in that window")
func creationStylesStayLocal() throws {
    var styles = MarkStyles()
    var form = rectangle()
    form.setText("3", for: .width)
    _ = try form.apply()
    #expect(styles[.rectangle] == red)
    form.setText("7", for: .width)
    let made = try form.apply()
    try styles.created(made)
    form.setText("9", for: .width)
    _ = try form.apply()
    #expect(styles[.rectangle].width.value == 7)
    #expect(styles[.circle] == red && MarkStyles()[.rectangle] == red)
}
