import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// A and B, 200 by 100 pixels each, each in a round of its own, as a window shows them at a pixel to a point.
private struct HeldBoard {
    let board: CommentedBoard
    let a: PanelID, b: PanelID
    private(set) var snapshot: BoardSnapshot
    var selection = BoardSelection()
    var held = HeldPictures()

    init() throws {
        board = try CommentedBoard("A")
        try board.run("add", "Review.tack", "A.png=B")
        (a, b) = (try board.picture("A"), try board.picture("B"))
        snapshot = try readSnapshot(board.url.path)
        selection.read(sheet, in: folder)
    }

    var sheet: BoardSheet { snapshot.board.sheets[0] }
    var folder: FileID { snapshot.folderID }
    /// What the window drew last.
    var drawn: DrawnBoard {
        DrawnBoard(
            layout: held.preview ?? BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
            viewport: Viewport(size: ViewSize(width: 800, height: 900), backingScale: 1))
    }

    mutating func select(_ pictures: PanelID...) {
        for (index, picture) in pictures.enumerated() {
            let frame = BoardLayout(sheet).placements.first { $0.panel.id == picture }!.imageFrame
            let point = ViewPoint(x: frame.minX + 50, y: frame.minY + 50)
            let still = DrawnBoard(layout: BoardLayout(sheet), projection: drawn.projection, viewport: drawn.viewport)
            selection.press(at: point, in: still, holding: index == 0 ? .none : .command, clicks: 1)
            selection.release(at: point, in: still)
        }
    }

    @discardableResult
    mutating func press(at x: Double, _ y: Double) -> Bool {
        held.press(at: ViewPoint(x: x, y: y), in: drawn, on: selection, of: sheet, in: folder)
    }

    mutating func drag(to x: Double, _ y: Double, snapping: Bool = false) {
        held.drag(to: ViewPoint(x: x, y: y), in: drawn, snapping: snapping)
    }

    mutating func release(at x: Double, _ y: Double, onBoard: Bool = true) -> HeldPictures.Outcome {
        held.release(at: ViewPoint(x: x, y: y), in: drawn, snapping: false, onBoard: onBoard)
    }

    /// The window read the board again.
    mutating func read() throws {
        snapshot = try readSnapshot(board.url.path)
        selection.read(sheet, in: folder)
        held.read(sheet, in: folder)
    }

    func band(of picture: PanelID, in layout: BoardLayout?) -> [Double]? {
        layout?.placements.first { $0.panel.id == picture }.map { [$0.labelFrame.minX, $0.labelFrame.minY] }
    }

    func position(of picture: PanelID) throws -> [Int]? {
        try board.onDisk.panels.first { $0.id == picture }?.position.map { [$0.x, $0.y] }
    }
}

/// The change of `outcome`, and what is said once `board` has it with nothing else.
private func change(_ outcome: HeldPictures.Outcome, on board: Board) throws -> (PictureChange, says: String) {
    guard case .change(let change, let report) = outcome else {
        throw TackError.boardNotFound(path: "expected a change, got \(outcome)")
    }
    let sheets = board.sheets.map { change.made(on: $0) ?? $0 }
    return (change, try #require(report.words(on: Board(revision: board.revision, sheets: sheets, comments: board.comments))))
}

@Test("The handle moves a picture by all the pointer went, shows it there until the board has it, and a click has its place typed")
func handleMovesPicture() throws -> Void {
    var window = try HeldBoard()
    var isTaken = window.press(at: 150, 24)
    #expect(!isTaken)
    window.select(window.a)
    isTaken = window.press(at: 150, 24)
    #expect(isTaken && window.held.isPressing)
    window.drag(to: 152, 26)
    #expect(window.held.preview == nil)
    let click = window.release(at: 152, 26)
    #expect(click == .type && !window.held.isPressing)

    window.press(at: 150, 24)
    window.drag(to: 190.4, 424.6)
    #expect(window.band(of: window.a, in: window.held.preview) == [40, 401])
    // B is in the round below, which goes on where A ends.
    #expect(window.band(of: window.b, in: window.held.preview) == [0, 629])
    let (move, words) = try change(window.release(at: 190, 424), on: window.snapshot.board)
    #expect(words == "Moved Picture 1, A to X 40, Y 400. 200 by 100 pixels")
    #expect(!window.held.isPressing && window.band(of: window.a, in: window.held.preview) == [40, 400])
    _ = try window.board.opened.make(move, in: window.folder) { _ in }
    #expect(try window.position(of: window.a) == [40, 400])
    try window.read()
    #expect(window.held.preview == nil && window.band(of: window.a, in: window.drawn.layout) == [40, 400])
}

@Test("Escape, a release off the board, a round added by another program and a write that failed leave the pictures where they were")
func heldPicturesGivenUp() throws -> Void {
    var window = try HeldBoard()
    window.select(window.a)
    window.press(at: 150, 24)
    window.drag(to: 190, 424)
    window.held.cancel()
    #expect(window.held.preview == nil && !window.held.isPressing)
    // The button is still down: what is left of the press does nothing.
    window.drag(to: 200, 500)
    #expect(window.held.preview == nil)
    let escaped = window.release(at: 200, 500)
    #expect(escaped == .nothing)
    window.press(at: 150, 24)
    window.drag(to: 190, 424)
    let outside = window.release(at: 190, 424, onBoard: false)
    #expect(outside == .nothing && window.held.preview == nil)

    // A label is the only thing another program changes: the drag goes on, and shows it.
    window.press(at: 150, 24)
    window.drag(to: 190, 424)
    try #require(try window.board.edit(at: 2, #"{"op":"label","id":"\#(window.b)","label":"C"}"#).status == 0)
    try window.read()
    #expect(window.band(of: window.a, in: window.held.preview) == [40, 400])
    #expect(window.held.preview?.placements.map(\.panel.label) == ["A", "C"])
    try window.board.run("add", "Review.tack", "A.png=D")
    try window.read()
    #expect(window.held.preview == nil && !window.held.isPressing)
    window.drag(to: 210, 424)
    let late = window.release(at: 210, 424)
    #expect(late == .nothing)
    #expect(try window.position(of: window.a) == nil)

    window.press(at: 150, 24)
    window.drag(to: 190, 424)
    _ = try change(window.release(at: 190, 424), on: window.snapshot.board)
    window.held.ended(isMade: false)
    #expect(window.held.preview == nil)
}

@Test("A board that moves under a pointer that does not takes the picture along, and Option snaps without the pointer moving")
func heldPictureFollowsView() throws -> Void {
    var window = try HeldBoard()
    window.select(window.a)
    window.press(at: 150, 24)
    window.drag(to: 354, 324)
    #expect(window.band(of: window.a, in: window.held.preview) == [204, 300])
    // Neither a frame with nothing moved nor a part of a pixel lays the sheet out again.
    let preview = try #require(window.held.preview)
    window.held.follow(window.drawn)
    #expect(window.held.preview?.sharesGeometry(with: preview) == true)
    window.drag(to: 354.3, 324.2)
    #expect(window.held.preview?.sharesGeometry(with: preview) == true)
    let drawn = window.drawn
    let panned = DrawnBoard(
        layout: drawn.layout, projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: -100))), viewport: drawn.viewport)
    window.held.follow(panned)
    #expect(window.band(of: window.a, in: window.held.preview) == [204, 400])
    window.held.follow(drawn)
    // B's image ends at 200, four pixels off.
    window.held.snap(true, in: drawn)
    #expect(window.band(of: window.a, in: window.held.preview)?[0] == 200)
    #expect(window.held.guideLines(in: window.held.preview!) == [SceneRect(x: 200, y: 348, width: 0, height: 328)])
    window.held.snap(false, in: drawn)
    #expect(window.band(of: window.a, in: window.held.preview) == [204, 300] && window.held.guideLines(in: drawn.layout) == [])
}

@Test("Nothing snaps to the top or the bottom of a picture that the one dragged pushes down, and the sides of that still take it")
func pushedPictureTakesNoEdge() throws -> Void {
    var window = try HeldBoard()
    window.select(window.a)
    window.press(at: 150, 24)
    // The top of A is two pixels from where B's was, and B goes below A by then.
    window.drag(to: 354, 250)
    window.held.snap(true, in: window.drawn)
    #expect(window.band(of: window.a, in: window.held.preview) == [200, 226])
    #expect(window.band(of: window.b, in: window.held.preview) == [0, 454])
    #expect(window.held.guides.map(\.targetEdge) == [.right])
}

@Test("Edges snap to the pictures in view now, not to those in view when the handle was pressed")
func snappingFollowsView() throws -> Void {
    var window = try HeldBoard()
    try #require(try window.board.edit(at: 2, #"{"op":"place","id":"\#(window.b)","position":[300,200]}"#).status == 0)
    try window.read()
    window.select(window.a)
    window.press(at: 150, 24)
    window.drag(to: 446, 624, snapping: true)
    #expect(window.band(of: window.a, in: window.held.preview) == [300, 600] && window.held.guides.map(\.target) == [window.b])
    // B, down to 348, is above the view.
    let drawn = window.drawn
    let below = DrawnBoard(
        layout: drawn.layout, projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: -400))), viewport: drawn.viewport)
    window.held.follow(below)
    #expect(window.band(of: window.a, in: window.held.preview) == [296, 1000] && window.held.guides.isEmpty)
    window.held.follow(drawn)
    #expect(window.band(of: window.a, in: window.held.preview) == [300, 600])
    // The band of B is in view, not B. Neither the pointer nor the board moved.
    let low = DrawnBoard(
        layout: drawn.layout, projection: drawn.projection, viewport: Viewport(size: ViewSize(width: 800, height: 240), backingScale: 1))
    window.held.follow(low)
    #expect(window.band(of: window.a, in: window.held.preview) == [296, 600] && window.held.guides.isEmpty)
    window.held.follow(drawn)
    #expect(window.band(of: window.a, in: window.held.preview) == [300, 600] && window.held.guides.map(\.target) == [window.b])
}

@Test("A number typed back to the one there was follows another program, one typed otherwise stays, and the name is the one the picture has by then")
func typedPlaceUnchanged() throws -> Void {
    var window = try HeldBoard()
    let place = { (x: Int, y: Int, label: String) in
        [#"{"op":"place","id":"\#(window.a)","position":[\#(x),\#(y)]}"#, #"{"op":"label","id":"\#(window.a)","label":"\#(label)"}"#]
    }
    func edit(at revision: Int, _ ops: [String]) throws { try #require(try window.board.edit(at: revision, ops[0], ops[1]).status == 0) }
    try edit(at: 2, place(100, 20, "Amber"))
    try window.read()
    window.select(window.a)
    _ = window.held.type(window.selection, of: window.sheet, in: window.folder)
    window.held.setText("1", for: .x)
    window.held.setText("100", for: .x)
    try edit(at: 3, place(300, 40, "Amber"))
    try window.read()
    #expect(window.held.text(for: .x) == "300" && window.held.text(for: .y) == "40")
    let idle = window.held.apply()
    #expect(idle == .nothing)

    _ = window.held.type(window.selection, of: window.sheet, in: window.folder)
    window.held.setText("90", for: .x)
    try edit(at: 4, place(300, 40, "Blue"))
    try window.read()
    #expect(window.held.text(for: .x) == "90")
    let (_, words) = try change(window.held.apply(), on: window.snapshot.board)
    #expect(words == "Moved Picture 1, Blue to X 90, Y 40. 200 by 100 pixels")
}

@Test("The picture others line up with stays where it is, also when one that comes beside it would push its round down, and else keeps its cell")
func alignedAcrossRounds() throws -> Void {
    var window = try HeldBoard()
    window.select(window.b, window.a)
    _ = try change(window.held.arrange(.align(.top), window.selection, of: window.sheet, in: window.folder), on: window.snapshot.board)
    #expect(window.band(of: window.a, in: window.held.preview) == [0, 0] && window.band(of: window.b, in: window.held.preview) == [0, 0])
    #expect(window.held.preview?.placements.map { $0.panel.position == nil } == [true, false])

    window.select(window.a, window.b)
    _ = try change(window.held.arrange(.align(.top), window.selection, of: window.sheet, in: window.folder), on: window.snapshot.board)
    #expect(window.band(of: window.a, in: window.held.preview) == [0, 228] && window.band(of: window.b, in: window.held.preview) == [0, 228])
}

@Test("The place typed shows before it is applied, a number refused says which, and what is typed stays as another program changes the board")
func typedPlace() throws -> Void {
    var window = try HeldBoard()
    window.select(window.b)
    let isTyped = window.held.type(window.selection, of: window.sheet, in: window.folder)
    #expect(isTyped && window.held.isTyping && window.held.text(for: .x) == "0" && window.held.text(for: .y) == "228")
    // Nothing typed detaches nothing.
    let idle = window.held.apply()
    #expect(idle == .nothing && !window.held.isTyping && window.held.preview == nil)

    window.held = HeldPictures()
    _ = window.held.type(window.selection, of: window.sheet, in: window.folder)
    window.held.setText("280", for: .x)
    #expect(window.band(of: window.b, in: window.held.preview) == [280, 228])
    window.held.setText("ten", for: .y)
    #expect(window.held.preview == nil)
    let refused = window.held.apply()
    #expect(refused == .refused(
        "The picture and its label band must fit between 0 and 9007199254740991 on each axis. Enter a whole number from 0 to 9007199254740843 for Y.",
        at: .y))
    #expect(window.held.isTyping)
    window.held.setText("-1", for: .y)
    guard case .refused(_, at: .y) = window.held.apply() else {
        Issue.record("a place above the sheet was not refused")
        return
    }
    window.held.setText("0", for: .y)

    // A moves meanwhile and pushes B's round down. What was typed stays.
    try #require(try window.board.edit(at: 2, #"{"op":"place","id":"\#(window.a)","position":[0,100]}"#).status == 0)
    try window.read()
    #expect(window.held.text(for: .x) == "280" && window.held.text(for: .y) == "0")
    #expect(window.band(of: window.b, in: window.held.preview) == [280, 0])
    let (move, _) = try change(window.held.apply(), on: window.snapshot.board)
    #expect(!window.held.isTyping)
    _ = try window.board.opened.make(move, in: window.folder) { _ in }
    #expect(try window.position(of: window.b) == [280, 0] && window.position(of: window.a) == [0, 100])
    try window.read()

    _ = window.held.type(window.selection, of: window.sheet, in: window.folder)
    try #require(try window.board.edit(at: 4, #"{"op":"place","id":"\#(window.b)","position":[300,20]}"#).status == 0)
    try window.read()
    #expect(window.held.text(for: .x) == "300" && window.held.text(for: .y) == "20")
    window.held.cancel()
    #expect(!window.held.isTyping)
}

@Test("Return to Grid takes only the place away, says how the picture lies then, and does nothing to one that lies there")
func returnToGrid() throws -> Void {
    var window = try HeldBoard()
    try #require(try window.board.edit(at: 2, #"{"op":"place","id":"\#(window.a)","position":[0,228]}"#).status == 0)
    try window.read()
    window.select(window.b)
    let idle = window.held.returnToGrid(window.selection, of: window.sheet, in: window.folder)
    #expect(idle == .nothing)
    window.selection.select(.picture(window.a))
    let (back, words) = try change(
        window.held.returnToGrid(window.selection, of: window.sheet, in: window.folder), on: window.snapshot.board)
    #expect(words == "Returned Picture 1, A to the grid at X 0, Y 0. 200 by 100 pixels")
    #expect(window.band(of: window.a, in: window.held.preview) == [0, 0])
    _ = try window.board.opened.make(back, in: window.folder) { _ in }
    #expect(try window.position(of: window.a) == nil)
}

@Test("The rounds below give way to a picture turned in its cell before that is written, and one with no room to turn on its sheet stays as it was")
func turnedInCell() throws -> Void {
    var window = try HeldBoard()
    window.select(window.a)
    let (turn, _) = try change(
        window.held.adjust(.turnRight, window.selection, of: window.sheet, in: window.folder), on: window.snapshot.board)
    #expect(window.held.preview?.placements[0].imageFrame == SceneRect(x: 0, y: 48, width: 100, height: 200))
    #expect(window.band(of: window.b, in: window.held.preview) == [0, 328])
    _ = try window.board.opened.make(turn, in: window.folder) { _ in }
    window.held.ended(isMade: true)
    try window.read()
    #expect(window.held.preview == nil && window.band(of: window.b, in: window.drawn.layout) == [0, 328])

    let low = #"{"op":"place","id":"\#(window.b)","position":[0,\#(SheetSize.maxSide - 148)]}"#
    try #require(try window.board.edit(at: 3, low).status == 0)
    try window.read()
    window.selection.select(.picture(window.b))
    let refused = window.held.adjust(.turnRight, window.selection, of: window.sheet, in: window.folder)
    #expect(refused == .refused("The picture and its label band must fit between 0 and 9007199254740991 on each axis. "
        + "Enter a whole number from 0 to 9007199254740743 for Y."))
    #expect(window.held.preview == nil)
}

@Test("A corner dragged scales the picture along the line to the one across it, from wherever it was pressed and through a zoom, and past that one nothing is written")
func scaledByCorner() throws -> Void {
    var window = try HeldBoard()
    window.select(window.a)
    // Three points off the corner at 200, 148.
    func press(at x: Double, _ y: Double) { _ = window.held.pressCorner(
        at: ViewPoint(x: x, y: y), in: window.drawn, on: window.selection, of: window.sheet, in: window.folder) }
    press(at: 203, 146)
    let clicked = window.held.release(at: ViewPoint(x: 203, y: 146), in: window.drawn, snapping: false, onBoard: true)
    #expect(clicked == .typeScale && !window.held.isPressing)

    press(at: 203, 146)
    window.drag(to: 103, 96)
    #expect(window.held.preview?.placements[0].imageFrame == SceneRect(x: 0, y: 48, width: 100, height: 50))
    #expect(window.band(of: window.b, in: window.held.preview) == [0, 178])
    let preview = try #require(window.held.preview)
    window.held.follow(window.drawn)
    #expect(window.held.preview?.sharesGeometry(with: preview) == true)
    // At two points to a pixel the corner across is at 0, 96.
    let near = DrawnBoard(
        layout: preview, projection: Projection(camera: Camera(scale: 2, offset: DevicePoint(x: 0, y: 0))), viewport: window.drawn.viewport)
    let released = window.held.release(at: ViewPoint(x: 103, y: 144), in: near, snapping: false, onBoard: true)
    let (scaled, words) = try change(released, on: window.snapshot.board)
    #expect(words == "Scaled Picture 1, A. X 0, Y 0. 50 by 25 pixels")
    _ = try window.board.opened.make(scaled, in: window.folder) { _ in }
    window.held.ended(isMade: true)
    try window.read()
    #expect(window.sheet.rounds[0].panels[0].transform.scale == 0.25 && window.held.preview == nil)

    press(at: 50, 73)
    window.drag(to: -30, 31)
    #expect(window.held.preview == nil)
    let past = window.held.release(at: ViewPoint(x: -30, y: 31), in: window.drawn, snapping: false, onBoard: true)
    #expect(past == .refused(
        "Each displayed side must round to between 1 and 65536 pixels. Enter a positive, finite scale that fits both sides.", at: .scale))
}

@Test("A corner dragged back to where the picture shows as large as before leaves it the scale it had, and a scale typed is taken as it is")
func scaledBackByCorner() throws -> Void {
    var window = try HeldBoard()
    // It shows 67 by 33 pixels, and with a scale of 0.3345 too.
    window.select(window.a)
    try #require(try window.board.edit(at: 2, #"{"op":"transform","id":"\#(window.a)","scale":0.3333}"#).status == 0)
    try window.read()
    window.held.pressCorner(at: ViewPoint(x: 67, y: 81), in: window.drawn, on: window.selection, of: window.sheet, in: window.folder)
    window.drag(to: 134, 114)
    #expect(window.held.preview?.placements[0].imageFrame.size == SceneSize(width: 133, height: 67))
    let back = window.held.release(at: ViewPoint(x: 67.3, y: 81), in: window.drawn, snapping: false, onBoard: true)
    #expect(back == .nothing && window.held.preview == nil)

    let isTyped = window.held.typeScale(window.selection, of: window.sheet, in: window.folder)
    try #require(isTyped)
    window.held.setText("0.3345", for: .scale)
    let typed = try change(window.held.apply(), on: window.snapshot.board).0
    _ = try window.board.opened.make(typed, in: window.folder) { _ in }
    try window.read()
    #expect(window.sheet.rounds[0].panels[0].transform.scale == 0.3345)

    // 405 pixels at a half show as 203. Back at the press the arithmetic falls short of that by less than a millionth, which is not 202.
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let size = PixelSize(width: 405, height: 405)!, half = try PictureTransform(source: size, scale: 0.5)
    let panel = Panel(id: .generate(), label: "A", image: image, size: size, transform: half)
    let sheet = BoardSheet(id: .initial, name: .initial, rounds: [Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel])!], marks: [])
    let opposite = ViewPoint(x: 700.1, y: 700.1), corner = ViewPoint(x: 700.1 + 203 * 0.35, y: 700.1 + 203 * 0.35)
    var gesture = try #require(ScaleGesture(on: sheet, picture: panel.id, pointer: ViewPoint(x: corner.x + 3, y: corner.y + 3), handle: corner))
    try gesture.move(to: ViewPoint(x: corner.x + 38, y: corner.y + 38), opposite: opposite, viewPointsPerPixel: 0.35)
    #expect(gesture.proposed?.displayed == SheetSize(width: 302, height: 302))
    try gesture.move(to: ViewPoint(x: corner.x + 3, y: corner.y + 3), opposite: opposite, viewPointsPerPixel: 0.35)
    #expect(gesture.proposed == half && gesture.release() == nil)
}

@Test("A scale goes on while its picture is put elsewhere or a round is added, by the mouse and in its number, and a drag ends once the picture shows another way")
func scaledElsewhere() throws -> Void {
    var window = try HeldBoard()
    window.select(window.a)
    let isTyped = window.held.typeScale(window.selection, of: window.sheet, in: window.folder)
    #expect(isTyped && window.held.fields == [.scale] && window.held.text(for: .scale) == "1")
    window.held.setText("0,5", for: .scale)
    try #require(try window.board.edit(at: 2, #"{"op":"place","id":"\#(window.a)","position":[40,400]}"#).status == 0)
    try window.read()
    #expect(window.held.text(for: .scale) == "0,5" && window.band(of: window.a, in: window.held.preview) == [40, 400])
    window.held.setText("0", for: .scale)
    let refused = window.held.apply()
    #expect(refused == .refused(
        "Each displayed side must round to between 1 and 65536 pixels. Enter a positive, finite scale that fits both sides.", at: .scale))
    #expect(window.held.isTyping && window.held.preview == nil)
    window.held.setText("0.5", for: .scale)
    let (typed, words) = try change(window.held.apply(), on: window.snapshot.board)
    #expect(words == "Scaled Picture 1, A. X 40, Y 400. 100 by 50 pixels")
    _ = try window.board.opened.make(typed, in: window.folder) { _ in }
    window.held.ended(isMade: true)
    try window.read()

    // The image ends at 140, 498.
    let corner = ViewPoint(x: 140, y: 498)
    window.held.pressCorner(at: corner, in: window.drawn, on: window.selection, of: window.sheet, in: window.folder)
    window.drag(to: 240, 548)
    try window.board.run("add", "Review.tack", "A.png=D")
    try window.read()
    #expect(window.held.isPressing && window.held.preview?.placements.count == 3)
    #expect(window.held.preview?.placements[0].imageFrame == SceneRect(x: 40, y: 448, width: 200, height: 100))
    try #require(try window.board.edit(
        at: 5, #"{"op":"transform","id":"\#(window.a)","flipX":true,"scale":0.5}"#).status == 0)
    try window.read()
    #expect(!window.held.isPressing && window.held.preview == nil)
}

@Test("A picture made smaller leaves the sheet as large as the marks around it need, before and after the write")
func scaledUnderInk() throws -> Void {
    let board = try transformBoard([200], height: 100)
    let ink = #"{"revision":7,"ops":[{"op":"create","type":"line","on":"board","from":[0,1],"to":[190,140],"width":2}]}"#
    try Data(ink.utf8).write(to: board.folder.url.appending(path: "ink.json"))
    try board.run("mark", "Review.tack", "ink.json")
    let current = try board.onDisk, sheet = current.sheets[0], folder = try board.identity
    var selection = BoardSelection()
    selection.read(sheet, in: folder)
    selection.select(.picture(sheet.rounds[0].panels[0].id))
    var held = HeldPictures()
    let isTyped = held.typeScale(selection, of: sheet, in: folder)
    try #require(isTyped)
    held.setText("0.5", for: .scale)
    #expect(held.preview?.bounds.size == SceneSize(width: 200, height: 148))
    let scaled = try change(held.apply(), on: current).0
    let written = try board.opened.make(scaled, in: folder) { _ in }.sheets[0]
    #expect(BoardLayout(rounds: written.rounds).bounds.size == SceneSize(width: 100, height: 98))
    #expect(written.minimumSize == SheetSize(width: 200, height: 148) && BoardLayout(written).bounds.size == SceneSize(width: 200, height: 148))
}

@Test("Why the place of several pictures is refused is of all of them, goes with the board as that changes, and goes away once they fit")
func refusalFollowsBoard() throws -> Void {
    var window = try HeldBoard()
    func place(_ id: PanelID, _ x: Int, _ y: Int) -> String { #"{"op":"place","id":"\#(id)","position":[\#(x),\#(y)]}"# }
    try #require(try window.board.edit(at: 2, place(window.b, 300, 200)).status == 0)
    try window.read()
    window.select(window.b, window.a)
    _ = window.held.type(window.selection, of: window.sheet, in: window.folder)
    let all = "All the pictures selected must fit between 0 and 9007199254740991 on each axis. "
    // A leads from the top edge, and B ends 348 below it.
    window.held.setText("9007199254740991", for: .y)
    #expect(window.held.reason == all + "Enter a whole number from 0 to 9007199254740643 for Y.")

    window.select(window.a, window.b)
    _ = window.held.type(window.selection, of: window.sheet, in: window.folder)
    window.held.setText("150", for: .y)
    #expect(window.held.reason == all + "Enter a whole number from 200 to 9007199254740843 for Y.")
    try #require(try window.board.edit(at: 3, place(window.a, 0, 20)).status == 0)
    try window.read()
    #expect(window.held.reason == all + "Enter a whole number from 180 to 9007199254740843 for Y.")
    try #require(try window.board.edit(at: 4, place(window.a, 0, 100)).status == 0)
    try window.read()
    #expect(window.held.reason == nil && window.band(of: window.a, in: window.held.preview) == [0, 50])
}

@Test("Option pressed during a drag snaps to nothing that the drag itself pushed out of view")
func snappingAfterPush() throws -> Void {
    var window = try HeldBoard()
    try #require(try window.board.edit(at: 2, #"{"op":"place","id":"\#(window.a)","position":[100,0]}"#).status == 0)
    try window.read()
    window.select(window.a)
    func frame() -> DrawnBoard {
        DrawnBoard(
            layout: window.drawn.layout, projection: window.drawn.projection,
            viewport: Viewport(size: ViewSize(width: 600, height: 400), backingScale: 1))
    }
    window.held.press(at: ViewPoint(x: 250, y: 24), in: frame(), on: window.selection, of: window.sheet, in: window.folder)
    // The image of B begins at 276, and at 526 once A reaches down to 398.
    window.held.drag(to: ViewPoint(x: 154, y: 274), in: frame(), snapping: false)
    #expect(window.band(of: window.a, in: window.held.preview) == [4, 250] && window.band(of: window.b, in: window.held.preview) == [0, 478])
    window.held.snap(true, in: frame())
    #expect(window.band(of: window.a, in: window.held.preview) == [4, 250] && window.held.guides.isEmpty)
    window.held.snap(false, in: frame())
    window.held.drag(to: ViewPoint(x: 154, y: 24), in: frame(), snapping: false)
    window.held.snap(true, in: frame())
    #expect(window.band(of: window.a, in: window.held.preview) == [0, 0] && window.held.guides.map(\.target) == [window.b])
}

@Test("What is said of a change is how the board written has the pictures, also where someone else put them or named them meanwhile")
func saidOfWrittenBoard() throws -> Void {
    var window = try HeldBoard()
    func turn() throws -> (PictureChange, PictureReport) {
        guard case .change(let change, let report) = window.held.adjust(.turnRight, window.selection, of: window.sheet, in: window.folder)
        else { throw TackError.boardNotFound(path: "a picture was not turned") }
        return (change, report)
    }
    window.select(window.b, window.a)
    let both = try turn(), other = #"{"op":"label","id":"\#(window.a)","label":"Blue"}"#
    try #require(try window.board.edit(at: 2, other, #"{"op":"place","id":"\#(window.a)","position":[400,50]}"#).status == 0)
    let three = try window.board.opened.make(both.0, in: window.folder) { _ in }
    #expect(both.1.words(on: three) == "Turned 2 pictures right. Picture 1, Blue is at X 400, Y 50. 100 by 200 pixels, turned right")
    try window.read()
    window.select(window.a)
    let one = try turn()
    try #require(try window.board.edit(at: 4, #"{"op":"place","id":"\#(window.a)","position":[10,60]}"#).status == 0)
    let five = try window.board.opened.make(one.0, in: window.folder) { _ in }
    #expect(one.1.words(on: five) == "Turned Picture 1, Blue right. X 10, Y 60. 200 by 100 pixels, upside down")
}

@Test("Pictures stay where they were let go until the board is read after the write, also when somebody put them back meanwhile")
func writtenPlaceIsRead() throws -> Void {
    var window = try HeldBoard()
    window.select(window.a)
    window.press(at: 150, 24)
    window.drag(to: 190, 424)
    let (move, _) = try change(window.release(at: 190, 424), on: window.snapshot.board)
    // A reading from before the write.
    try window.read()
    #expect(window.band(of: window.a, in: window.held.preview) == [40, 400])
    _ = try window.board.opened.make(move, in: window.folder) { _ in }
    window.held.ended(isMade: true)
    #expect(window.band(of: window.a, in: window.held.preview) == [40, 400])
    try #require(try window.board.edit(at: 3, #"{"op":"place","id":"\#(window.a)","position":null}"#).status == 0)
    try window.read()
    #expect(window.held.preview == nil)
}

@Test("What is said of a picture tells where it lies, how large it shows, which way round and how much of it others cover")
func placeInWords() throws -> Void {
    var window = try HeldBoard()
    let a = window.a, b = window.b
    #expect(BoardLayout(window.sheet).telling(of: b) == "Picture 2, B is at X 0, Y 228. 200 by 100 pixels")
    try #require(try window.board.edit(
        at: 2, #"{"op":"transform","id":"\#(a)","flipX":true,"quarterTurns":1,"scale":0.5}"#,
        #"{"op":"place","id":"\#(b)","position":[0,100]}"#).status == 0)
    try window.read()
    #expect(BoardLayout(window.sheet).telling(of: a)
        == "Picture 1, A is at X 0, Y 0. 50 by 100 pixels, mirrored horizontally, turned right, partly obscured")
    #expect(BoardLayout(window.sheet).telling(of: .generate()) == nil)
}

/// Presses, drags and typing in the crop of A, whose sides are the edges of the image as long as nothing turned it.
extension HeldBoard {
    /// The numbers in the four fields.
    fileprivate var edges: [String] { held.fields.map(held.text) }
    fileprivate var kept: SceneRect? { held.crop?.kept }

    fileprivate mutating func press(_ handle: CropDrag.Handle, at x: Double, _ y: Double) {
        held.press(handle, at: ViewPoint(x: x, y: y), in: drawn)
    }

    fileprivate mutating func crop() -> Bool { held.crop(selection, of: sheet, in: folder) }
}

@Test("A crop is chosen by its handles and in numbers with the picture as it was behind it, and Apply alone changes that, once")
func croppedByHand() throws -> Void {
    var window = try HeldBoard()
    let none = window.crop()
    window.select(window.a)
    let one = window.crop()
    #expect(!none && one && window.held.isTyping && window.held.name == "Picture 1, A")
    #expect(window.held.fields.map(\.name) == ["Crop Left", "Crop Top", "Crop Right", "Crop Bottom"])
    #expect(window.edges == ["0", "0", "200", "100"] && window.held.crop?.source.frame == SceneRect(x: 0, y: 48, width: 200, height: 100))

    window.press(.left, at: 2, 98)
    window.drag(to: 22, 90)
    #expect(window.held.isPressing && window.edges == ["20", "0", "200", "100"] && window.kept == SceneRect(x: 20, y: 48, width: 180, height: 100))
    #expect(window.held.preview == nil)
    let left = window.release(at: 22, 90)
    #expect(left == .nothing && window.held.isCropping && !window.held.isPressing)
    // The window loses the keys in the middle of the next drag.
    window.press(.right, at: 200, 98)
    window.drag(to: 150, 98)
    #expect(window.edges == ["20", "0", "150", "100"])
    window.held.cancelPress()
    #expect(window.edges == ["20", "0", "200", "100"] && window.held.isCropping && !window.held.isPressing)
    let late = window.release(at: 150, 98)
    #expect(late == .nothing && window.edges == ["20", "0", "200", "100"])
    // Let go above the board, the lower side is one pixel from the upper one, and the arrows go on from there.
    window.press(.bottom, at: 110, 148)
    window.drag(to: 110, 120)
    let above = window.release(at: 110, -30, onBoard: false)
    #expect(above == .nothing && window.edges == ["20", "0", "200", "1"])
    let up = window.held.nudge(.up, .bottom), along = window.held.nudge(.left, .bottom), down = window.held.nudge(.down, .bottom)
    #expect(up == .nothing && along == .nothing && down == .nothing && window.edges == ["20", "0", "200", "2"])
    #expect(window.held.words(for: .bottomLeft) == "Crop Left 20, Crop Bottom 2")
    window.press(.topLeft, at: 20, 48)
    let click = window.release(at: 21, 49)
    #expect(click == .typeEdge(.left) && window.edges == ["20", "0", "200", "2"])

    window.held.setText("90", for: .bottom)
    window.held.setText("180", for: .right)
    #expect(window.kept == SceneRect(x: 20, y: 48, width: 160, height: 90) && window.held.isTouched)
    let (crop, words) = try change(window.held.apply(), on: window.snapshot.board)
    #expect(words == "Cropped Picture 1, A. X 0, Y 0. 160 by 90 pixels" && !window.held.isTyping && window.kept == nil)
    #expect(window.held.preview?.placements[picture: window.a]?.imageFrame == SceneRect(x: 0, y: 48, width: 160, height: 90))
    _ = try window.board.opened.make(crop, in: window.folder) { _ in }
    try window.read()
    #expect(try window.position(of: window.a) == nil)
    #expect(window.held.preview == nil && window.sheet.rounds[0].panels[0].transform.storedCrop == .init(x: 20, y: 0, width: 160, height: 90))

    _ = window.crop()
    #expect(window.edges == ["20", "0", "180", "90"] && window.held.crop?.source.frame == SceneRect(x: -20, y: 48, width: 200, height: 100))
    window.held.setText("30", for: .left)
    window.held.setText("20", for: .left)
    #expect(!window.held.isTouched)
    let same = window.held.apply()
    #expect(same == .nothing && !window.held.isTyping)
}

@Test("Edges typed that leave nothing of the picture are refused with their field, and the handles go on from the last ones that do not")
func croppedOutOfRange() throws -> Void {
    var window = try HeldBoard()
    try #require(try window.board.edit(at: 2, #"{"op":"transform","id":"\#(window.b)","scale":0.1}"#).status == 0)
    try window.read()
    window.select(window.a)
    _ = window.crop()
    let whole = "The crop must fit inside 200 × 100 pixels. Choose whole pixel edges with at least one pixel across and down."
    window.held.setText("10", for: .left)
    for (text, field) in [("abc", PictureField.top), ("100", .top), ("-1", .top)] {
        window.held.setText(text, for: field)
        let outcome = window.held.apply()
        #expect(outcome == .refused(whole, at: field) && window.kept == SceneRect(x: 10, y: 48, width: 190, height: 100) && window.held.isTouched)
    }
    window.press(.right, at: 200, 98)
    window.drag(to: 180, 98)
    _ = window.release(at: 180, 98)
    #expect(window.held.reason == nil && window.edges == ["10", "0", "180", "100"])

    window.held.cancel()
    window.selection.select(.picture(window.b))
    _ = window.crop()
    // Three pixels of it show as less than half of one.
    window.held.setText("197", for: .left)
    let tiny = window.held.apply()
    #expect(tiny == .refused(
        "At the scale of the picture each side of the crop must show from 1 to 65536 pixels long. Choose a larger or a smaller part.", at: .left))
    #expect(window.kept == SceneRect(x: 0, y: 276, width: 20, height: 10))
}

@Test("A drag of a crop that is given up brings back what was typed before it, and an arrow key that moves nothing leaves that")
func croppedAfterTyping() throws -> Void {
    var window = try HeldBoard()
    try #require(try window.board.edit(at: 2, #"{"op":"transform","id":"\#(window.b)","scale":0.1}"#).status == 0)
    try window.read()
    window.select(window.a)
    _ = window.crop()
    let whole = "The crop must fit inside 200 × 100 pixels. Choose whole pixel edges with at least one pixel across and down."
    window.held.setText("20", for: .left)
    window.held.setText("", for: .top)
    window.press(.right, at: 200, 98)
    window.drag(to: 150, 98)
    #expect(window.edges == ["20", "0", "150", "100"] && window.held.reason == nil)
    window.held.cancelPress()
    #expect(window.edges == ["20", "", "200", "100"] && window.held.reason == whole)
    // The board is read again in the middle of the next one.
    window.press(.right, at: 200, 98)
    window.drag(to: 150, 98)
    try #require(try window.board.edit(at: 3, #"{"op":"label","id":"\#(window.b)","label":"C"}"#).status == 0)
    try window.read()
    window.held.cancelPress()
    let refused = window.held.apply()
    #expect(window.edges == ["20", "", "200", "100"] && refused == .refused(whole, at: .top))

    let out = window.held.nudge(.right, .right), along = window.held.nudge(.up, .right)
    #expect(out == .nothing && along == .nothing && window.edges == ["20", "", "200", "100"] && window.held.reason == whole)
    let inward = window.held.nudge(.left, .right)
    #expect(inward == .nothing && window.edges == ["20", "0", "199", "100"] && window.held.reason == nil)

    window.held.cancel()
    window.selection.select(.picture(window.b))
    _ = window.crop()
    // Five pixels show as one, and four as none.
    window.held.setText("195", for: .left)
    let last = window.held.nudge(.right, .left)
    #expect(last == .refused(
        "At the scale of the picture each side of the crop must show from 1 to 65536 pixels long. Choose a larger or a smaller part."))
    #expect(window.edges == ["195", "0", "200", "100"] && window.held.reason == nil)
}

@Test("A crop goes on with its picture where another program moves that, also in the middle of a drag, and ends when it shows another way or is gone")
func croppedElsewhere() throws -> Void {
    var window = try HeldBoard()
    func edit(at revision: Int, _ op: String) throws { try #require(try window.board.edit(at: revision, op).status == 0) }
    window.select(window.a)
    _ = window.crop()
    window.held.setText("20", for: .left)
    window.held.setText("x", for: .top)
    try edit(at: 2, #"{"op":"place","id":"\#(window.a)","position":[40,400]}"#)
    try window.read()
    #expect(window.edges == ["20", "x", "200", "100"] && window.kept == SceneRect(x: 60, y: 448, width: 180, height: 100))
    window.held.setText("0", for: .top)
    window.press(.right, at: 240, 498)
    window.drag(to: 220, 498)
    try edit(at: 3, #"{"op":"place","id":"\#(window.a)","position":[140,400]}"#)
    try window.read()
    // The pointer stays where it is, and the picture went a hundred to the right under it.
    #expect(window.held.isPressing && window.edges == ["20", "0", "180", "100"])
    window.held.follow(window.drawn)
    #expect(window.edges == ["20", "0", "80", "100"])
    window.held.cancelPress()
    #expect(window.edges == ["20", "0", "200", "100"] && window.kept == SceneRect(x: 160, y: 448, width: 180, height: 100))
    let (crop, _) = try change(window.held.apply(), on: window.snapshot.board)
    _ = try window.board.opened.make(crop, in: window.folder) { _ in }
    try window.read()
    let panels = window.sheet.rounds.flatMap(\.panels)
    #expect(panels.map(\.transform.storedCrop) == [.init(x: 20, y: 0, width: 180, height: 100), nil])
    #expect(try window.position(of: window.a) == [160, 400])

    _ = window.crop()
    try edit(at: 5, #"{"op":"transform","id":"\#(window.a)","crop":[20,0,180,100],"flipX":true}"#)
    try window.read()
    #expect(!window.held.isCropping && !window.held.isTyping && window.held.crop == nil)
    _ = window.crop()
    try edit(at: 6, #"{"op":"deletePanel","panels":["\#(window.a)"]}"#)
    try window.read()
    #expect(!window.held.isCropping && !window.held.isTyping)
}
