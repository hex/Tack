import TackCore
import TackViewer
import Testing

private let view = Viewport(size: ViewSize(width: 400, height: 240), backingScale: 2)

private func board(scale: Double = 2, x: Double, y: Double = 0) -> DrawnBoard {
    DrawnBoard(
        layout: BoardLayout(rounds: []), projection: Projection(camera: Camera(scale: scale, offset: DevicePoint(x: x, y: y))), viewport: view)
}

private let sheet = SheetID.initial
private let another = SheetID(rawValue: "s-00000000-0000-4000-8000-000000000002")!

private func time(_ seconds: Double) -> MediaTime { MediaTime(seconds: seconds) }

@Test("What lies over a board that is moved shows where the frame on the screen has it, and then where the next one does")
func overlayWaitsForItsFrame() {
    var frames = ComingFrames()
    frames.add(board(x: 100, y: 40), of: sheet, at: time(10), now: time(9.98))
    #expect(frames.steps.isEmpty)
    // Two frames are on their way while the first one is on the screen: 16 and 12 pixels further, 8 and 6 points, each time.
    frames.add(board(x: 116, y: 28), of: sheet, at: time(20), now: time(19.98))
    frames.add(board(x: 132, y: 16), of: sheet, at: time(20.01), now: time(19.99))
    #expect(frames.steps == [
        .init(end: time(20), scale: 1, x: -16, y: 12),
        .init(end: time(20.01), scale: 1, x: -8, y: 6),
    ])
    // The second one is on the screen by now, and the first one plays no part.
    frames.add(board(x: 132, y: 16), of: sheet, at: time(20.02), now: time(20.005))
    #expect(frames.steps == [.init(end: time(20.01), scale: 1, x: -8, y: 6)])
    // The board rests, and what lies over it does too.
    frames.add(board(x: 132, y: 16), of: sheet, at: time(20.04), now: time(20.03))
    #expect(frames.steps.isEmpty)
}

@Test("What lies over a board that is zoomed is as far from the upper left as the frame on the screen has it")
func overlayWaitsForAZoom() {
    var frames = ComingFrames()
    frames.add(board(scale: 2, x: 0, y: 30), of: sheet, at: time(1), now: time(0.98))
    // The scene's point 100 goes from 100 points right of the edge to 200 less 50, and from 115 points below it to 200 less 30.
    frames.add(board(scale: 4, x: -100, y: -60), of: sheet, at: time(2), now: time(1.98))
    #expect(frames.steps == [.init(end: time(2), scale: 0.5, x: 25, y: 30)])
}

@Test("What lies over a board keeps its size in points when the window comes to a display with twice the pixels, and still waits for a pan")
func overlayOnAnotherDisplay() {
    let layout = BoardLayout(rounds: [])
    func board(backingScale: Double, scale: Double, x: Double, y: Double) -> DrawnBoard {
        DrawnBoard(
            layout: layout, projection: Projection(camera: Camera(scale: scale, offset: DevicePoint(x: x, y: y))),
            viewport: Viewport(size: view.size, backingScale: backingScale))
    }
    var frames = ComingFrames()
    frames.add(board(backingScale: 1, scale: 1, x: 30, y: 10), of: sheet, at: time(1), now: time(0.98))
    // The board is as large as before in points, and 5 points further right: 70 pixels are 35 points.
    frames.add(board(backingScale: 2, scale: 2, x: 70, y: 20), of: sheet, at: time(2), now: time(1.98))
    #expect(frames.steps == [.init(end: time(2), scale: 1, x: -5, y: 0)])
}

@Test("What lies over a sheet does not wait where another sheet was")
func overlayOfAnotherSheet() {
    var frames = ComingFrames()
    frames.add(board(x: 100), of: sheet, at: time(1), now: time(0.98))
    frames.add(board(x: 300), of: another, at: time(2), now: time(1.98))
    #expect(frames.steps.isEmpty)
}

@Test("What lies around a picture that is moved waits for the frames that have the picture there")
func outlineWaitsForItsPicture() throws {
    let place = board(x: 100)
    let first = DrawnBoard(layout: BoardLayout(rounds: []), projection: place.projection, viewport: view)
    let second = DrawnBoard(layout: BoardLayout(rounds: []), projection: place.projection, viewport: view)
    var frames = ComingFrames()
    frames.add(first, of: sheet, at: time(1), now: time(0.98))
    #expect(frames.layouts.isEmpty)
    frames.add(second, of: sheet, at: time(2), now: time(1.98))
    frames.add(second, of: sheet, at: time(2.01), now: time(1.99))
    // The view stays, so nothing else waits.
    #expect(frames.steps.isEmpty)
    #expect(frames.layouts.map(\.end) == [time(2)])
    #expect(try #require(frames.layouts.first).layout.sharesGeometry(with: first.layout))
}
