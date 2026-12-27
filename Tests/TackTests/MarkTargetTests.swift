import TackCore
import TackViewer
import Testing

/// A board of one image 1,000 pixels square with one short line on the board, read as a window reads it.
private func markedSquare() throws -> BoardSnapshot {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "t.tack", in: folder).status == 0)
    try writeImage(folder.path("square.png"), width: 1000, height: 1000)
    #expect(try tack("add", "t.tack", "square.png", in: folder).status == 0)
    try mark("t.tack", revision: 1, [line(markM, on: "board", from: [10, 10], to: [20, 20])], in: folder)
    let snapshot = try readSnapshot(folder.path("t.tack"))
    let bounds = BoardLayout(rounds: snapshot.board.rounds).bounds
    try #require(bounds.minX == 0 && bounds.minY == 0 && bounds.maxX >= 1000 && bounds.maxY >= 1000)
    return snapshot
}

/// 480 device pixels square: one cell at scale 1 with the scene's origin at its top-left corner.
private let squareView = Viewport(size: ViewSize(width: 480, height: 480), backingScale: 1)
/// Scale 1, showing scene (0, 0) to (480, 480): the cell 0,0 at 1x.
private let wide = Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))
/// Scale 2, showing scene (220, 220) to (460, 460), about (340, 340). At 2x a cell is 240 across: the
/// cell 1,1 holds the centre, 1,0 and 0,1 are 100 away from it, the upper one first, and 0,0 is 100
/// away both ways. From the top-left, row by row, they would come 0,0 first and 1,1 last.
private let close = Camera(scale: 2, offset: DevicePoint(x: -440, y: -440))
private let closeCells = [
    MarkCell(column: 1, row: 1), MarkCell(column: 1, row: 0), MarkCell(column: 0, row: 1), MarkCell(column: 0, row: 0),
]

private func keys(_ generation: Int, at scale: Double, _ cells: [MarkCell]) -> [MarkTileKey] {
    cells.map { MarkTileKey(generation: generation, scale: MarkScale(covering: scale), cell: $0) }
}

@Test("During a glide the tiles of the view the camera comes to rest at are wanted after the frame's own and the start's, nearest that view's centre first; with no glide nothing more is wanted")
func targetTilesAreWantedLast() throws {
    let snapshot = try markedSquare()
    // The start camera shows scene (480, 0) to (960, 480): the cell 1,0 at 1x.
    let start = Camera(scale: 1, offset: DevicePoint(x: -480, y: 0))

    var gliding = TestOverlay()
    _ = gliding.accept(snapshot, fit: true)
    let generation = try #require(gliding.pending).number
    _ = gliding.plan(camera: wide, viewport: squareView, start: start, target: close)
    #expect(gliding.takeRequests(limit: .max).map(\.key)
        == keys(generation, at: 1, [MarkCell(column: 0, row: 0), MarkCell(column: 1, row: 0)]) + keys(generation, at: 2, closeCells))

    // At rest the camera is its own target, and a frame given no target has none.
    for target in [wide, nil] {
        var resting = TestOverlay()
        _ = resting.accept(snapshot, fit: true)
        let generation = try #require(resting.pending).number
        _ = resting.plan(camera: wide, viewport: squareView, target: target)
        #expect(resting.takeRequests(limit: .max).map(\.key) == keys(generation, at: 1, [MarkCell(column: 0, row: 0)]))
    }
}

/// 960 device pixels square.
private let largeView = Viewport(size: ViewSize(width: 960, height: 960), backingScale: 1)
/// Scale 2.5, showing scene (0, 0) to (384, 384): 16 cells at 4x, each 120 across.
private let near = Camera(scale: 2.5, offset: DevicePoint(x: 0, y: 0))
/// Scale 5, showing scene (0, 0) to (192, 192): 16 cells at 8x, each 60 across.
private let nearer = Camera(scale: 5, offset: DevicePoint(x: 0, y: 0))

/// How many of `requests` are for tiles at `scale`.
private func count(_ requests: [MarkTileRequest], at scale: Double) -> Int {
    requests.count { $0.key.scale == MarkScale(covering: scale) }
}

/// Ends the painting of each of `requests`, which the overlay keeps.
private func finish(_ requests: some Sequence<MarkTileRequest>, in overlay: inout TestOverlay) {
    for request in requests {
        let kept = overlay.prepared(request.key, paint(request))
        #expect(kept)
    }
}

@Test("Of six lanes, a glide's frames hold at most two for their own tiles and the tiles of the view the camera comes to rest at hold at most four, and neither takes a lane of the other's; at rest the frame's own tiles take all six")
func aGlideSharesTheLanes() throws {
    let snapshot = try markedSquare()

    // At rest all six lanes paint the frame's own tiles, the six it wants most.
    var resting = TestOverlay()
    _ = resting.accept(snapshot, fit: true)
    let generation = try #require(resting.pending).number
    let plan = resting.plan(camera: near, viewport: largeView, target: near)
    #expect(plan.cells.count == 16)
    let atRest = resting.takeRequests(limit: 6)
    #expect(atRest.map(\.key) == keys(generation, at: 4, Array(plan.cells.prefix(6))))

    // A glide begins while they are painted: the target's tiles wait for a lane.
    _ = resting.plan(camera: near, viewport: largeView, target: nearer)
    #expect(resting.takeRequests(limit: 6).isEmpty)
    // The first lane free goes to the target, with five of the frame's tiles still painted.
    finish(atRest.prefix(1), in: &resting)
    let first = resting.takeRequests(limit: 6)
    #expect((first.count, count(first, at: 8)) == (1, 1))
    // With one of the frame's tiles painted and one of the target's, the frame takes one lane more and
    // the target three.
    finish(atRest.dropFirst().prefix(4), in: &resting)
    let next = resting.takeRequests(limit: 6)
    #expect((next.count, count(next, at: 4), count(next, at: 8)) == (4, 1, 3))

    // A glide from the start: two of the frame's tiles and four of the target's, the most wanted of each.
    var gliding = TestOverlay()
    _ = gliding.accept(snapshot, fit: true)
    _ = gliding.plan(camera: near, viewport: largeView, target: nearer)
    let shared = gliding.takeRequests(limit: 6)
    #expect((shared.count, count(shared, at: 4), count(shared, at: 8)) == (6, 2, 4))
    #expect(shared.prefix(2).map(\.key) == keys(generation, at: 4, Array(plan.cells.prefix(2))))
    #expect(gliding.takeRequests(limit: 6).isEmpty)
    // A lane the frame gives back paints the frame's next tile, though twelve of the target's wait.
    let ofFrame = shared.filter { $0.key.scale == MarkScale(covering: 4) }
    let ofTarget = shared.filter { $0.key.scale == MarkScale(covering: 8) }
    finish(ofFrame.prefix(1), in: &gliding)
    let forFrame = gliding.takeRequests(limit: 6)
    #expect((forFrame.count, count(forFrame, at: 4)) == (1, 1))
    // A lane the target gives back paints the target's next tile, though thirteen of the frame's wait.
    finish(ofTarget.prefix(1), in: &gliding)
    let forTarget = gliding.takeRequests(limit: 6)
    #expect((forTarget.count, count(forTarget, at: 8)) == (1, 1))

    // The camera comes to rest with six tiles painted, five of them its own now: none starts until a
    // lane is free, and then every lane goes to the frame's own tiles.
    let rest = gliding.plan(camera: nearer, viewport: largeView, target: nearer)
    #expect(rest.cells.count == 16)
    #expect(gliding.takeRequests(limit: 6).isEmpty)
    finish(ofFrame.dropFirst() + forFrame + ofTarget.dropFirst() + forTarget, in: &gliding)
    let own = gliding.takeRequests(limit: 6)
    #expect((own.count, count(own, at: 8)) == (6, 6))
}

@Test("The tiles of the view the camera comes to rest at stay while the window lets others go, for as long as that view is the target; once the target changes, those not started are not painted, and those painted go as any other tile does")
func targetTilesStayWhileTheirTargetDoes() throws {
    let snapshot = try markedSquare()
    // At 32x a 480 x 480 view shows one cell, 15 scene pixels across; the window has room for
    // 2 x (480 / 240 + 2) x (480 / 240 + 2) = 32 tiles.
    func camera(column: Int, row: Int) -> Camera {
        Camera(scale: 32, offset: DevicePoint(x: Double(-480 * column), y: Double(-480 * row)))
    }
    /// Paints and uploads what a frame drawn at `column` of row 1 asks for while the camera heads to
    /// `target`. Returns the tiles it asked for.
    func pan(_ overlay: inout TestOverlay, toColumn column: Int, target: Camera) -> [MarkTileKey] {
        _ = overlay.plan(camera: camera(column: column, row: 1), viewport: squareView, target: target)
        let requests = overlay.takeRequests(limit: 6)
        finish(requests, in: &overlay)
        overlay.uploadsCompleted(overlay.upload(while: { _ in true }) { $0 }, failure: nil)
        return requests.map(\.key)
    }
    var overlay = TestOverlay()
    _ = overlay.accept(snapshot, fit: true)
    let generation = try #require(overlay.pending).number
    func key(column: Int, row: Int) -> MarkTileKey {
        MarkTileKey(generation: generation, scale: MarkScale(covering: 32), cell: MarkCell(column: column, row: row))
    }

    // The camera heads to the cell 0,0 while 40 frames pan along row 1: each paints its own cell, and the
    // first the target's too, which no later frame asks for again.
    let resting = camera(column: 0, row: 0)
    #expect(pan(&overlay, toColumn: 0, target: resting) == [key(column: 0, row: 1), key(column: 0, row: 0)])
    for column in 1..<40 {
        #expect(pan(&overlay, toColumn: column, target: resting) == [key(column: column, row: 1)], "column \(column)")
    }
    // The window let go of the frames' first cells meanwhile: a frame back at column 0 paints it again.
    #expect(pan(&overlay, toColumn: 0, target: resting) == [key(column: 0, row: 1)])

    // The camera now heads to the cell 0,2. After 40 more frames the tile of the target before is gone
    // as theirs are: a frame that heads there again paints it again.
    let other = camera(column: 0, row: 2)
    #expect(pan(&overlay, toColumn: 0, target: other) == [key(column: 0, row: 2)])
    for column in 1..<40 {
        #expect(pan(&overlay, toColumn: column, target: other) == [key(column: column, row: 1)], "column \(column)")
    }
    #expect(pan(&overlay, toColumn: 39, target: resting) == [key(column: 0, row: 0)])

    // A glide starts four of its target's sixteen tiles. When the target changes, the twelve not started
    // are not wanted: the lanes the four give back paint the new target's.
    var gliding = TestOverlay()
    _ = gliding.accept(snapshot, fit: true)
    _ = gliding.plan(camera: near, viewport: largeView, target: nearer)
    let started = gliding.takeRequests(limit: 6).filter { $0.key.scale == MarkScale(covering: 8) }
    #expect(started.count == 4)
    // Scale 5 showing scene (480, 480) to (672, 672): the cells 8 to 11 each way at 8x.
    let elsewhere = Camera(scale: 5, offset: DevicePoint(x: -2400, y: -2400))
    _ = gliding.plan(camera: near, viewport: largeView, target: elsewhere)
    #expect(gliding.takeRequests(limit: 6).isEmpty)
    finish(started, in: &gliding)
    let after = gliding.takeRequests(limit: 6)
    #expect(after.count == 4)
    #expect(after.allSatisfy { $0.key.scale == MarkScale(covering: 8) && (8...11).contains($0.key.cell.column) && (8...11).contains($0.key.cell.row) })
}

@Test("A frame uploads the painted tiles it needs first, then the start's, then those of the view the camera comes to rest at, and the rest after them")
func targetTilesUploadAheadOfTheRest() throws {
    let snapshot = try markedSquare()
    var overlay = TestOverlay()
    _ = overlay.accept(snapshot, fit: true)
    let generation = try #require(overlay.pending).number
    let bounds = BoardLayout(rounds: snapshot.board.rounds).bounds
    func needed(by camera: Camera) -> [MarkTileKey] {
        let scale = MarkScale(covering: camera.scale)
        return MarkCell.needed(for: bounds, camera: camera, viewport: largeView, at: scale)
            .map { MarkTileKey(generation: generation, scale: scale, cell: $0) }
    }
    /// Paints every tile frames drawn with `camera` ask for, with no upload.
    func paintAll(camera: Camera, start: Camera?, target: Camera?) {
        while true {
            _ = overlay.plan(camera: camera, viewport: largeView, start: start, target: target)
            let requests = overlay.takeRequests(limit: 6)
            if requests.isEmpty { return }
            finish(requests, in: &overlay)
        }
    }
    // A frame at 2.5x paints its 16 tiles at 4x, which no frame uploads.
    paintAll(camera: near, start: nil, target: nil)
    // Frames at 0.4x need tiles at 0.5x, the start at 10x needs 16 at 16x, and the camera heads to 5x,
    // which needs 16 at 8x.
    let far = Camera(scale: 0.4, offset: DevicePoint(x: 0, y: 0))
    let start = Camera(scale: 10, offset: DevicePoint(x: 0, y: 0))
    paintAll(camera: far, start: start, target: nearer)
    let own = needed(by: far)
    #expect(needed(by: start).count == 16)
    #expect(needed(by: nearer).count == 16)
    let uploaded = overlay.upload(while: { _ in true }) { $0 }
    #expect(Array(uploaded.prefix(own.count + 32)) == own + needed(by: start) + needed(by: nearer))
    #expect(Set(uploaded.dropFirst(own.count + 32)) == Set(needed(by: near)))
}

@Test("When the camera comes to rest, the tiles painted for that view are the frame's own: none is asked for twice, those under way are waited for, and the frame draws them")
func targetTilesBecomeTheFramesOwn() throws {
    let snapshot = try markedSquare()
    var overlay = TestOverlay()
    _ = overlay.accept(snapshot, fit: true)
    let generation = try #require(overlay.pending).number
    settle(&overlay, camera: wide, viewport: squareView)

    // A glide to 2x paints one of the four tiles there and has the other three under way.
    _ = overlay.plan(camera: wide, viewport: squareView, target: close)
    let ahead = overlay.takeRequests(limit: 6)
    #expect(ahead.map(\.key) == keys(generation, at: 2, closeCells))
    finish(ahead.prefix(1), in: &overlay)
    overlay.uploadsCompleted(overlay.upload(while: { _ in true }) { $0 }, failure: nil)

    // At rest the frame needs those four: it asks for none again, and draws the one ready as its own.
    let rest = overlay.plan(camera: close, viewport: squareView, target: nil)
    #expect(rest.cells == closeCells)
    #expect(overlay.takeRequests(limit: 6).isEmpty)
    #expect(rest.draws.first?.key == keys(generation, at: 2, closeCells)[0])
    #expect(!rest.drawsOwnTiles(of: generation))
    finish(ahead.dropFirst(), in: &overlay)
    overlay.uploadsCompleted(overlay.upload(while: { _ in true }) { $0 }, failure: nil)
    let sharp = overlay.plan(camera: close, viewport: squareView, target: nil)
    #expect(sharp.drawsOwnTiles(of: generation))
    #expect(overlay.takeRequests(limit: 6).isEmpty)
}

@Test("With fewer of a target's tiles waiting than its lanes, one take fills all six: the target's tiles start, and the frame's own take every lane left")
func aShortTargetQueueLeavesNoLaneIdle() throws {
    let snapshot = try markedSquare()
    // At 20x tiles are painted at 32x, 15 scene pixels across, and a 960 pixel view shows 48 scene pixels.
    // These views hang over the board's top-left corner: 15 scene pixels wide inside it, and 15, 30 and
    // 45 tall, one, two and three cells.
    for (waiting, offsetY) in [(1, 660.0), (2, 360.0), (3, 60.0)] {
        var overlay = TestOverlay()
        _ = overlay.accept(snapshot, fit: true)
        let corner = Camera(scale: 20, offset: DevicePoint(x: 660, y: offsetY))
        _ = overlay.plan(camera: near, viewport: largeView, target: corner)
        let taken = overlay.takeRequests(limit: 6)
        #expect((count(taken, at: 4), count(taken, at: 32)) == (6 - waiting, waiting), "\(waiting) waiting")
        #expect(overlay.takeRequests(limit: 6).isEmpty, "\(waiting) waiting")
    }
}

@Test("A set of marks replaced while a glide paints for it gives back every lane: once its six paintings end, none of them kept, a glide's first take is two of the frame's tiles and four of the target's again")
func aDroppedSetGivesBackItsLanes() throws {
    let snapshot = try markedSquare()
    var overlay = TestOverlay()
    _ = overlay.accept(snapshot, fit: true)
    _ = overlay.plan(camera: near, viewport: largeView, target: nearer)
    let dropped = overlay.takeRequests(limit: 6)
    #expect((count(dropped, at: 4), count(dropped, at: 8)) == (2, 4))

    // The same board accepted again is a new set: the one before, never shown, is dropped.
    #expect(layOutFits(overlay.accept(snapshot, fit: false)) == nil)
    let generation = try #require(overlay.pending).number
    #expect(generation != dropped[0].key.generation)
    _ = overlay.plan(camera: near, viewport: largeView, target: nearer)
    #expect(overlay.takeRequests(limit: 6).isEmpty)
    for request in dropped {
        let kept = overlay.prepared(request.key, paint(request))
        #expect(!kept)
    }
    let taken = overlay.takeRequests(limit: 6)
    #expect(taken.allSatisfy { $0.key.generation == generation })
    #expect((count(taken, at: 4), count(taken, at: 8)) == (2, 4))
    #expect(overlay.takeRequests(limit: 6).isEmpty)
}

@Test("Past its room a window lets go first of tiles painted for a target the camera no longer heads to, which no frame has needed since: a tile last needed long before them stays, one of them that a frame needed since stays as any tile does, and those of the target now stay")
func staleTargetTilesGoFirst() throws {
    let snapshot = try markedSquare()
    // At 32x a 480 x 480 view shows one cell; the window has room for 32 tiles.
    func camera(column: Int, row: Int) -> Camera {
        Camera(scale: 32, offset: DevicePoint(x: Double(-480 * column), y: Double(-480 * row)))
    }
    /// Paints and uploads what a frame drawn with `camera` asks for while the camera heads to `target`.
    /// Returns the tiles it asked for.
    func draw(_ overlay: inout TestOverlay, _ camera: Camera, target: Camera?) -> [MarkTileKey] {
        _ = overlay.plan(camera: camera, viewport: squareView, target: target)
        let requests = overlay.takeRequests(limit: 6)
        finish(requests, in: &overlay)
        overlay.uploadsCompleted(overlay.upload(while: { _ in true }) { $0 }, failure: nil)
        return requests.map(\.key)
    }
    var overlay = TestOverlay()
    _ = overlay.accept(snapshot, fit: true)
    let generation = try #require(overlay.pending).number
    func key(column: Int, row: Int) -> MarkTileKey {
        MarkTileKey(generation: generation, scale: MarkScale(covering: 32), cell: MarkCell(column: column, row: row))
    }

    // A frame paints the cell 0,1, which no later frame needs. A glide from the cell 60,1 then paints
    // the cell 5,3 ahead, and a frame there needs it.
    #expect(draw(&overlay, camera(column: 0, row: 1), target: nil) == [key(column: 0, row: 1)])
    let moving = camera(column: 60, row: 1)
    #expect(draw(&overlay, moving, target: camera(column: 5, row: 3)) == [key(column: 60, row: 1), key(column: 5, row: 3)])
    #expect(draw(&overlay, camera(column: 5, row: 3), target: nil) == [])
    // 40 frames at 60,1 each head to another cell of row 3, and each paints that cell: with the three
    // tiles before, 43 for a room of 32.
    for column in 10..<50 {
        #expect(draw(&overlay, moving, target: camera(column: column, row: 3)) == [key(column: column, row: 3)], "column \(column)")
    }
    // The 11 that went are the oldest of row 3 no frame needed: the target now is held, and so is the
    // one before it.
    #expect(draw(&overlay, moving, target: camera(column: 49, row: 3)) == [])
    #expect(draw(&overlay, moving, target: camera(column: 21, row: 3)) == [])
    #expect(draw(&overlay, moving, target: camera(column: 20, row: 3)) == [key(column: 20, row: 3)])
    // The cell a frame needed after it was painted ahead is held, and so is the first cell of all.
    #expect(draw(&overlay, camera(column: 5, row: 3), target: nil) == [])
    #expect(draw(&overlay, camera(column: 0, row: 1), target: nil) == [])
}

@Test("With none of the frame's tiles waiting, a glide's target still takes four lanes of six, and a tile the next frame needs starts at once on one of the two left")
func targetLeavesTwoLanesFree() throws {
    let snapshot = try markedSquare()
    var overlay = TestOverlay()
    _ = overlay.accept(snapshot, fit: true)
    settle(&overlay, camera: near, viewport: largeView)
    _ = overlay.plan(camera: near, viewport: largeView, target: nearer)
    let ahead = overlay.takeRequests(limit: 6)
    #expect((ahead.count, count(ahead, at: 8)) == (4, 4))
    #expect(overlay.takeRequests(limit: 6).isEmpty)
    // Scale 2.5 showing scene (480, 0) to (864, 384): 16 cells at 4x the window has not painted.
    let aside = Camera(scale: 2.5, offset: DevicePoint(x: -1200, y: 0))
    _ = overlay.plan(camera: aside, viewport: largeView, target: nearer)
    let own = overlay.takeRequests(limit: 6)
    #expect((own.count, count(own, at: 4)) == (2, 2))
}

@Test("A tile painted for a target that a frame then draws in place of a finer one stays as any tile does: once the camera has moved away, younger tiles of targets it no longer heads to go before it")
func aTargetTileDrawnAsAStandInIsOrdinary() throws {
    let snapshot = try markedSquare()
    // At 32x a 480 x 480 view shows one cell, 15 scene pixels across; the window has room for 32 tiles.
    func camera(column: Int, row: Int) -> Camera {
        Camera(scale: 32, offset: DevicePoint(x: Double(-480 * column), y: Double(-480 * row)))
    }
    /// Paints and uploads what a frame drawn with `camera` asks for while the camera heads to `target`.
    /// Returns the tiles it asked for.
    func draw(_ overlay: inout TestOverlay, _ camera: Camera, target: Camera?) -> [MarkTileKey] {
        _ = overlay.plan(camera: camera, viewport: squareView, target: target)
        let requests = overlay.takeRequests(limit: 6)
        finish(requests, in: &overlay)
        overlay.uploadsCompleted(overlay.upload(while: { _ in true }) { $0 }, failure: nil)
        return requests.map(\.key)
    }
    var overlay = TestOverlay()
    _ = overlay.accept(snapshot, fit: true)
    let generation = try #require(overlay.pending).number
    func key(column: Int, row: Int) -> MarkTileKey {
        MarkTileKey(generation: generation, scale: MarkScale(covering: 32), cell: MarkCell(column: column, row: row))
    }

    // A glide from the cell 60,1 heads to 16x at the board's corner, which shows scene (0, 0) to (30, 30):
    // one cell at 16x, painted ahead.
    let moving = camera(column: 60, row: 1)
    let corner = Camera(scale: 16, offset: DevicePoint(x: 0, y: 0))
    let coarser = MarkTileKey(generation: generation, scale: MarkScale(covering: 16), cell: MarkCell(column: 0, row: 0))
    #expect(draw(&overlay, moving, target: corner) == [key(column: 60, row: 1), coarser])
    // The next frame shows the marks, its own tile ready.
    #expect(draw(&overlay, moving, target: corner) == [])
    #expect(overlay.displayed?.number == generation)
    // A frame at 32x there needs the cell 0,0 at 32x, which is not painted: it draws the 16x tile in
    // its place, and never needs that tile.
    let standingIn = overlay.plan(camera: camera(column: 0, row: 0), viewport: squareView)
    #expect(standingIn.cells == [MarkCell(column: 0, row: 0)])
    #expect(standingIn.scale == MarkScale(covering: 32))
    #expect(standingIn.draws.map(\.key) == [coarser])
    // The camera moves away. 40 frames at 60,1 each head to another cell of row 3 and paint it: with the
    // two tiles before, 42 for a room of 32.
    for column in 10..<50 {
        #expect(draw(&overlay, moving, target: camera(column: column, row: 3)) == [key(column: column, row: 3)], "column \(column)")
    }
    // The 10 that went are the oldest of row 3: the 16x tile a frame drew is held.
    #expect(draw(&overlay, moving, target: corner) == [])
    #expect(draw(&overlay, moving, target: camera(column: 20, row: 3)) == [])
    #expect(draw(&overlay, moving, target: camera(column: 19, row: 3)) == [key(column: 19, row: 3)])
}
