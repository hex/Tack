@testable import TackCore
@testable import TackViewer
import Testing

/// Five pictures, A to E, of 400 x 136 pixels in one round of three columns: a cell is 400 x 184 with its label band of
/// 48, and 80 lie between cells. The bands start at (0, 0), (480, 0) and (960, 0), and at (0, 264) and (480, 264) in the
/// row below.
private struct FivePictures {
    let round = RoundID.generate()
    let panels = (0..<5).map { index in
        Panel(
            id: .generate(), label: ["A", "B", "C", "D", "E"][index],
            image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "\(index)", count: 64))!, fileExtension: "png")!,
            size: PixelSize(width: 400, height: 136)!)
    }
    let folder = FileID(device: 1, inode: 1)

    /// The sheet without the pictures `gone` names.
    func sheet(without gone: String = "") -> BoardSheet {
        let left = panels.filter { !gone.contains($0.label!) }
        return BoardSheet(id: .initial, name: .initial, rounds: [Round(id: round, columns: ColumnCount(3)!, panels: left)!], marks: [])
    }

    /// The sheet as `camera` shows it in a view of 1200 x 800 points, one device pixel each.
    func drawn(by camera: Camera) -> DrawnBoard {
        DrawnBoard(layout: BoardLayout(rounds: sheet().rounds), projection: Projection(camera: camera), viewport: view)
    }

    /// The letters of the pictures selected, then the one that leads.
    func letters(_ selection: BoardSelection) -> String {
        func letter(_ id: PanelID) -> String { panels.first { $0.id == id }!.label! }
        let lead = if case .picture(let id) = selection.lead { letter(id) } else { "none" }
        return selection.pictures.map(letter).joined() + " led by " + lead
    }
}

private let view = Viewport(size: ViewSize(width: 1200, height: 800), backingScale: 1)

@Test("A click selects a picture, Shift the pictures from the one clicked plainly to this one, also with Command held, and Command takes one out: the last one left leads. While the button is down nothing is pasted, and no command of a chip has its round selected. Command-A selects all, the first leads. An arrow key goes to the picture beside or below, the last of a shorter row. A picture another program takes away while the button is down on a selected one is all that a press given up loses")
func clicksAndKeysSelectPictures() {
    let five = FivePictures()
    // One point per pixel, the board's corner at (100, 100): the middle of B's image is at (780, 216), of C's at (1260, 216),
    // which is outside the view, of D's at (300, 480) and of E's at (780, 480).
    let drawn = five.drawn(by: Camera(scale: 1, offset: DevicePoint(x: 100, y: 100)))
    var selection = BoardSelection()
    selection.read(five.sheet(), in: five.folder)
    func click(_ x: Double, _ y: Double, _ key: PressKey = .none) {
        selection.press(at: ViewPoint(x: x, y: y), in: drawn, holding: key, clicks: 1)
        selection.release(at: ViewPoint(x: x, y: y), in: drawn)
    }
    #expect(five.letters(selection) == " led by none")
    click(780, 216)
    #expect(five.letters(selection) == "B led by B")
    // Where both keys are held, the window says Shift.
    click(780, 480, .shift)
    #expect(five.letters(selection) == "BCDE led by E")
    click(780, 480, .command)
    #expect(five.letters(selection) == "BCD led by D")
    selection.selectAll()
    #expect(five.letters(selection) == "ABCDE led by A")
    // C's band, at the left end of it.
    click(1070, 110)
    #expect(five.letters(selection) == "C led by C")
    selection.move(.down, extending: false)
    #expect(five.letters(selection) == "E led by E")

    selection.selectAll()
    func paste() -> BoardAction? { BoardFocus(holder: .canvas, isCovered: false, isRowOpen: false).action(for: .paste, on: selection) }
    selection.press(at: ViewPoint(x: 300, y: 480), in: drawn, holding: .none, clicks: 1)
    #expect(paste() == nil && selection.selecting(five.round) == nil && selection.isPressing)
    selection.read(five.sheet(without: "B"), in: five.folder)
    selection.cancelPress()
    #expect(paste() == .paste)
    #expect(selection.selecting(five.round)?.round == five.round && selection.selecting(.generate()) == nil)
    #expect(five.letters(selection) == "ACDE led by A")
}

@Test("A drag with Shift from the ground adds the pictures under its rectangle to those selected before, as the rectangle is now, and Escape has those alone again. Space has the first of them fill the view and then goes back, until the view is moved: then it fills the view once more. A double-click does the same, and a round fills the view with all its pictures and their labels")
func rectangleSelectsAndSpaceFits() throws {
    let five = FivePictures()
    var selection = BoardSelection()
    selection.read(five.sheet(), in: five.folder)
    // At half size with the board's corner at (100, 100), A's image is at (100, 124) to (300, 192), B's from x 340 to 540
    // and C's from 580 to 780. The row below starts at y 232, so (320, 210) is on the ground.
    let half = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: 100))
    func at(_ x: Double, _ y: Double) -> ViewPoint { ViewPoint(x: x, y: y) }
    func click(_ point: ViewPoint, _ clicks: Int, by camera: Camera) -> BoardPlace? {
        selection.press(at: point, in: five.drawn(by: camera), holding: .none, clicks: clicks)
        return selection.release(at: point, in: five.drawn(by: camera))
    }
    func drag(to point: ViewPoint) -> ViewVector? { selection.drag(to: point, in: five.drawn(by: half)) }
    /// Where Space, or a double-click, takes the view from `camera`.
    func fit(from camera: Camera) throws -> Camera {
        let next = selection.toggleFit(from: camera, in: view)
        return try #require(next)
    }
    #expect(click(at(200, 160), 1, by: half) == nil)
    selection.press(at: at(320, 210), in: five.drawn(by: half), holding: .shift, clicks: 1)
    #expect(drag(to: at(323, 210)) == nil)
    #expect(selection.rectangle == nil)
    #expect(drag(to: at(700, 150)) == nil)
    #expect(selection.rectangle == SceneRect(x: 440, y: 100, width: 760, height: 120))
    #expect(five.letters(selection) == "ABC led by C")
    _ = drag(to: at(400, 150))
    #expect(five.letters(selection) == "AB led by B")
    selection.cancelPress()
    #expect(five.letters(selection) == "A led by A")
    #expect(selection.rectangle == nil)

    // A fills 1160 of the 1200 points across: its middle, (200, 116), is at the view's.
    let fitted = try fit(from: half)
    expectClose(fitted, scale: 2.9, offset: (20, 63.6))
    expectClose(try fit(from: fitted), scale: 0.5, offset: (100, 100))
    _ = try fit(from: half)
    selection.viewMoved()
    let panned = fitted.panned(by: ViewVector(dx: 30, dy: 0), in: view)
    expectClose(try fit(from: panned), scale: 2.9, offset: (20, 63.6))
    expectClose(try fit(from: fitted), scale: 2.9, offset: (50, 63.6))

    let b = try #require(five.panels.first { $0.label == "B" }).id
    #expect(click(at(440, 160), 1, by: half) == nil)
    #expect(click(at(440, 160), 2, by: half) == .image(b))
    // B's middle is (680, 116).
    let onB = try fit(from: half)
    expectClose(onB, scale: 2.9, offset: (-1372, 63.6))
    #expect(click(at(600, 400), 1, by: onB) == nil)
    #expect(click(at(600, 400), 2, by: onB) == .image(b))
    expectClose(try fit(from: onB), scale: 0.5, offset: (100, 100))

    selection.selectRound()
    #expect(selection.round == five.round)
    #expect(selection.pictures == [])
    // The five with their labels are 1360 x 448, so 1160 / 1360 fits them across.
    let scale = 1160.0 / 1360
    expectClose(try fit(from: half), scale: scale, offset: (20, 400 - 224 * scale))
}

@Test("A picture pointed at from outside is selected and fills the view, and Space goes back to where the view was: also after several, one after another, and after the same one twice. A press under way is given up. A picture the sheet does not have changes nothing")
func picturePointedAtFillsTheView() throws {
    let five = FivePictures()
    var selection = BoardSelection()
    selection.read(five.sheet(), in: five.folder)
    let half = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: 100))
    func point(at label: String, from camera: Camera) throws -> Camera {
        let picture = try #require(five.panels.first { $0.label == label }).id
        let next = selection.fill(with: picture, from: camera, in: view)
        return try #require(next)
    }
    selection.press(at: ViewPoint(x: 440, y: 160), in: five.drawn(by: half), holding: .none, clicks: 1)
    #expect(selection.isPressing)
    let onA = try point(at: "A", from: half)
    expectClose(onA, scale: 2.9, offset: (20, 63.6))
    #expect(five.letters(selection) == "A led by A" && !selection.isPressing)
    let onB = try point(at: "B", from: onA)
    expectClose(onB, scale: 2.9, offset: (-1372, 63.6))
    expectClose(try point(at: "B", from: onB), scale: 2.9, offset: (-1372, 63.6))
    let back = selection.toggleFit(from: onB, in: view)
    expectClose(try #require(back), scale: 0.5, offset: (100, 100))

    let gone = selection.fill(with: .generate(), from: half, in: view)
    #expect(gone == nil && five.letters(selection) == "B led by B")
}

@Test("A click outside the picture that fills the view goes back to where the view was: on the ground with nothing selected, on another picture with that one selected. The board moves under the pointer then, so the click after it of a double-click does nothing. A click on the picture itself, one with Command or Shift on another, a drag, and a click once the view was moved by hand leave the view where it is, and so does one on a picture of the round that fills it")
func clickOutsideGoesBack() throws {
    let five = FivePictures()
    var selection = BoardSelection()
    selection.read(five.sheet(), in: five.folder)
    let half = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: 100))
    /// Has A fill the view, or all of its round: A's image then reaches from (20, 202.8) to (1180, 597.2), and B's starts at x 1412.
    func fill(withRound: Bool = false) throws -> Camera {
        selection.select(.picture(five.panels[0].id))
        if withRound { selection.selectRound() }
        let next = selection.toggleFit(from: half, in: view)
        return try #require(next)
    }
    func click(_ x: Double, _ y: Double, _ key: PressKey = .none, _ clicks: Int = 1, by camera: Camera) -> BoardPlace? {
        selection.press(at: ViewPoint(x: x, y: y), in: five.drawn(by: camera), holding: key, clicks: clicks)
        return selection.release(at: ViewPoint(x: x, y: y), in: five.drawn(by: camera))
    }
    /// Where the last click takes the view back to.
    func back() -> Camera? { selection.goBack(in: view) }

    let onA = try fill()
    #expect(click(600, 650, by: onA) == nil)
    #expect(five.letters(selection) == " led by none")
    expectClose(try #require(back()), scale: 0.5, offset: (100, 100))
    #expect(back() == nil)
    // A's image is at (200, 160) of the board gone back to.
    #expect(click(200, 160, .none, 2, by: half) == nil)
    #expect(five.letters(selection) == " led by none" && back() == nil)
    #expect(click(200, 160, by: half) == nil)
    #expect(five.letters(selection) == "A led by A" && back() == nil)

    _ = try fill()
    #expect(click(1500, 400, by: onA) == nil)
    #expect(five.letters(selection) == "B led by B")
    expectClose(try #require(back()), scale: 0.5, offset: (100, 100))
    #expect(click(1500, 400, .none, 2, by: half) == nil)
    #expect(five.letters(selection) == "B led by B" && back() == nil)

    _ = try fill()
    #expect(click(600, 400, by: onA) == nil && back() == nil)
    for key in [PressKey.command, .shift] {
        _ = try fill()
        #expect(click(1500, 400, key, by: onA) == nil && back() == nil)
        #expect(five.letters(selection) == "AB led by B")
    }
    _ = try fill()
    selection.press(at: ViewPoint(x: 600, y: 650), in: five.drawn(by: onA), holding: .none, clicks: 1)
    #expect(selection.release(at: ViewPoint(x: 650, y: 650), in: five.drawn(by: onA)) == nil && back() == nil)
    _ = try fill()
    selection.viewMoved()
    #expect(click(600, 650, by: onA) == nil && back() == nil)

    // The round fills the view across, with B's image from x 429 to 771 and y 250 to 366.
    let onRound = try fill(withRound: true)
    #expect(click(600, 300, by: onRound) == nil && back() == nil)
    #expect(five.letters(selection) == "B led by B")
}
