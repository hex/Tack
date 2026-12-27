import TackCore
import TackViewer
import Testing

private struct PinPicture {
    let id = PanelID.generate()
    let round = RoundID.generate()
    let size = PixelSize(width: 200, height: 100)!

    func drawn(_ digit: String = "a", covered: Double = 0) -> DrawnBoard {
        let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: digit, count: 64))!, fileExtension: "png")!
        let panel = Panel(id: id, label: "A", image: image, size: size)
        let row = Round(id: round, columns: ColumnCount(1)!, panels: [panel])!
        // The layout starts the image at (0,48). Put it at (20,40) in view points.
        return DrawnBoard(
            layout: BoardLayout(rounds: [row]),
            projection: Projection(camera: Camera(scale: 4, offset: DevicePoint(x: 40, y: -112))),
            viewport: Viewport(size: ViewSize(width: 420, height: 240), backingScale: 2,
                               coveredTop: covered, coveredLeft: covered))
    }
}

@Test("A click keeps the press pixel. Four points of travel cancel even after coming back")
func pinPressPixel() throws {
    let picture = PinPicture()
    let board = picture.drawn()
    let press = ViewPoint(x: 101.5, y: 161.5)
    var aim = PinAim(panel: picture.id)
    let missed = aim.press(at: press, in: picture.drawn(covered: 102))
    #expect(missed == "Click inside the chosen picture.")
    #expect(aim.release(at: press, in: board) == nil)
    let message = aim.press(at: press, in: board)
    #expect(message == nil)
    let result = aim.release(at: ViewPoint(x: 103.5, y: 161.5), in: board)
    let pick = try #require(result)
    #expect(pick.pixel == CommentPixel(x: 40, y: 60))
    #expect(pick.image == board.layout.placements[0].panel.image)
    #expect(pick.size == picture.size)

    aim.press(at: press, in: board)
    aim.drag(to: ViewPoint(x: 105.5, y: 161.5))
    aim.drag(to: press)
    #expect(aim.release(at: press, in: board) == nil)
    aim.press(at: ViewPoint(x: 20, y: 40), in: board)
    #expect(aim.release(at: ViewPoint(x: 20, y: 39), in: board) == nil)
}

@Test("One frame with another image under the same ID cancels the click")
func pinPictureSwap() {
    let picture = PinPicture()
    let board = picture.drawn()
    let point = ViewPoint(x: 100, y: 100)
    var aim = PinAim(panel: picture.id)
    aim.press(at: point, in: board)
    aim.follow(picture.drawn("b"))
    #expect(aim.release(at: point, in: board) == nil)
    aim.press(at: point, in: board)
    #expect(aim.release(at: point, in: picture.drawn("b")) == nil)
}

@Test("The last whole pixel fits. A bad X comes first and the typed digits stay untouched")
func pinExactEntry() throws {
    var entry = PinEntry(x: "0199", y: "99")
    let size = PinPicture().size
    let pixel = try entry.pixel(in: size)
    #expect(pixel == CommentPixel(x: 199, y: 99))
    #expect(entry.x == "0199")
    entry.y = "100"
    for bad in ["200", "-1", "+1", "1.5", ""] {
        entry.x = bad
        #expect(throws: PinEntry.Failure.x(199)) { try entry.pixel(in: size) }
        #expect(entry.x == bad)
    }
    entry.x = "0"
    #expect(throws: PinEntry.Failure.y(99)) { try entry.pixel(in: size) }
}

@Test("The bubble turns inward at all four corners without moving the pixel centre")
func pinAtEdges() throws {
    let board = PinPicture().drawn(covered: 20)
    let placement = board.layout.placements[0]
    for (x, tipX, left) in [(0, 21.0, 21.0), (199, 419.0, 397.0)] {
        for (y, tipY, top) in [(0, 41.0, 41.0), (99, 239.0, 217.0)] {
            let pin = try #require(PinBadge(number: 5, at: CommentPixel(x: x, y: y), on: placement, in: board))
            #expect(pin.tip == ViewPoint(x: tipX, y: tipY))
            #expect(pin.frame == ViewRect(x: left, y: top, width: 22, height: 22))
        }
    }
}

@Test("A chosen pin beats a higher number at the same spot in either order")
func overlappingPins() throws {
    let board = PinPicture().drawn()
    let pins = try [Int64(8), 5].map { number in
        try #require(PinBadge(number: number, at: CommentPixel(x: 40, y: 60), on: board.layout.placements[0], in: board))
    }
    let centre = ViewPoint(x: 112, y: 150)
    #expect(PinBadge.hit(centre, in: pins) == 8)
    #expect(PinBadge.hit(centre, in: pins.reversed(), chosen: 5) == 5)
    #expect(PinBadge.hit(ViewPoint(x: 122, y: 140), in: pins) == nil)
}
