import TackCore
import TackViewer
import Testing

@Test("Nearest sampling only at a whole number of device pixels per image pixel, with the drawn pan snapped to device pixels")
func samplingFollowsTheRatioAndThePan() {
    // Actual Size with the pan between device pixels: drawn at whole pixels, sampled nearest.
    let actual = Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 10.25, y: -3.5)))
    #expect(actual.sampling == .nearest)
    #expect(actual.offset == DevicePoint(x: 10, y: -4))
    // 200%, also whole.
    let double = Projection(camera: Camera(scale: 2, offset: DevicePoint(x: 10.75, y: 3)))
    #expect(double.sampling == .nearest)
    #expect(double.offset == DevicePoint(x: 11, y: 3))
    // A 100 x 200 image at scene (180, 248) covers whole device pixels: (11 + 360, 3 + 496), 200 x 400.
    #expect(double.deviceRect(of: SceneRect(x: 180, y: 248, width: 100, height: 200))
        == DeviceRect(x: 371, y: 499, width: 200, height: 400))

    // A fractional ratio keeps the pan as it is and samples linearly.
    let between = Projection(camera: Camera(scale: 1.5, offset: DevicePoint(x: 10.25, y: 3)))
    #expect(between.sampling == .bilinear)
    #expect(between.offset == DevicePoint(x: 10.25, y: 3))
    #expect(Projection(camera: Camera(scale: 1.0000001, offset: DevicePoint(x: 0, y: 0))).sampling == .bilinear)

    // Below 100%, linear between mipmap levels too.
    #expect(Projection(camera: Camera(scale: 0.999, offset: DevicePoint(x: 0, y: 0))).sampling == .trilinear)
    #expect(Projection(camera: Camera(scale: 0.5, offset: DevicePoint(x: 0.5, y: 0))).sampling == .trilinear)
    #expect(Projection(camera: Camera(scale: 0.5, offset: DevicePoint(x: 0.5, y: 0))).offset == DevicePoint(x: 0.5, y: 0))
}

@Test("The visible set keeps every panel whose label band or image overlaps the view, and no other; the visible images, only those whose image does")
func visibleSetIncludesLabelBands() {
    let small = SmallBoard()
    let layout = BoardLayout(board: small.board)
    // 180 x 125 points at 2x is 360 x 250 device pixels; at scale 1 with offset (0, -100) the view
    // shows scene x from 0 to 360 and y from 100 to 350.
    let viewport = Viewport(size: ViewSize(width: 180, height: 125), backingScale: 2)
    let projection = Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: -100)))

    let inView = projection.placementsInView(of: layout, in: viewport)

    // A0 and A1: their images (y 48 to 248) overlap. A2 starts at x 360, touching the right edge only.
    // A3 and A4: only their label bands (y 328 to 376) overlap; their images start at y 376.
    // B0 and B1 start at y 656, below the view.
    #expect(inView.map(\.placement.panel.id) == [small.a[0].id, small.a[1].id, small.a[3].id, small.a[4].id])
    #expect(inView.map(\.imageInView) == [true, true, false, false])
    #expect(projection.visibleImages(of: layout, in: viewport).map(\.panel.id) == [small.a[0].id, small.a[1].id])
}

@Test("Clip space runs from -1 to 1 across the drawable, y up")
func clipRectOfAnImage() {
    // Drawable 360 x 250. A0's image (0, 48, 100, 200) lands at device (0, -52) to (100, 148).
    let viewport = Viewport(size: ViewSize(width: 180, height: 125), backingScale: 2)
    let projection = Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: -100)))
    let clip = projection.clipRect(of: SceneRect(x: 0, y: 48, width: 100, height: 200), in: viewport)
    // left 0 / 360 x 2 - 1, right 100 / 360 x 2 - 1, top 1 - (-52) / 250 x 2, bottom 1 - 148 / 250 x 2.
    #expect(abs(clip.left - -1) < 1e-6)
    #expect(abs(clip.right - -0.44444445) < 1e-6)
    #expect(abs(clip.top - 1.416) < 1e-6)
    #expect(abs(clip.bottom - -0.184) < 1e-6)
}

@Test("At 32x, far out along a 300-panel row, panel edges land on the device pixel the camera puts them on")
func clipRectFarFromTheOrigin() {
    // One round of 300 in one row, the widest image 2860: cell 2860 wide, band 200, pitch 2940. The
    // last panel, 1300 x 790, sits at x 299 x 2940 = 879,060 and y 200.
    let digest = ImageRef(digest: ImageDigest(rawValue: String(repeating: "b", count: 64))!, fileExtension: "png")!
    let sizes = (0..<300).map { index in
        index == 274 ? PixelSize(width: 2860, height: 2054)! : index == 299 ? PixelSize(width: 1300, height: 790)!
            : PixelSize(width: 922, height: 2054)!
    }
    let panels = sizes.map { Panel(id: .generate(), label: nil, image: digest, size: $0) }
    let board = Board.empty.appending(Round(id: .generate(), columns: ColumnCount(300)!, panels: panels)!)
    let last = BoardLayout(board: board).placements[299].imageFrame
    #expect(last == SceneRect(x: 879_060, y: 200, width: 1300, height: 790))

    // 3024 x 1964 device pixels. At 32x the image's top-left corner is at 32 x (879,060, 200) =
    // (28,129,920, 6400) plus the offset (-28,128,921, -5899): device (999, 501). An odd offset that
    // large is not a Float32 value (spacing 2 above 2^24), so adding in Float32 would put it at 1000.
    let viewport = Viewport(size: ViewSize(width: 1512, height: 982), backingScale: 2)
    let projection = Projection(camera: Camera(scale: 32, offset: DevicePoint(x: -28_128_921, y: -5899)))
    let clip = projection.clipRect(of: last, in: viewport)
    // left 999 / 3024 x 2 - 1 = -0.3392857; top 1 - 501 / 1964 x 2 = 0.4898167.
    #expect(abs(clip.left - -0.3392857) < 1e-6)
    #expect(abs(clip.top - 0.4898167) < 1e-6)
}

@Test("A frame plans its marks from the camera it draws, not the one a glide heads to: tiles at the least power of two at or above its scale, for the cells where the view and the board meet, each painted from the whole ordered mark list")
func overlayUsesDrawnCamera() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "d.tack", in: folder).status == 0)
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    try writeImage(folder.path("b.png"), width: 100, height: 60, shade: 1)
    let added = try tack("add", "d.tack", "-c", "2", "a.png=A", "b.png=B", in: folder).output(AddOutput.self)
    // M on the second panel at its pixel (10, 12), then N on the board at (190, 60), in that order.
    let m = "m-00000000-0000-4000-8000-00000000000a"
    let n = "m-00000000-0000-4000-8000-00000000000b"
    try mark("d.tack", revision: 1, [
        ["op": "create", "id": m, "type": "line", "on": added.panels[1].id, "from": [10, 12], "to": [20, 12]],
        ["op": "create", "id": n, "on": "board", "type": "line", "from": [190, 60], "to": [200, 60]],
    ], in: folder)
    let snapshot = try readSnapshot(folder.path("d.tack"))
    let layout = BoardLayout(board: snapshot.board)
    // Cells 100 wide and 48 + 60 tall, 80 apart: the second image starts at (180, 48).
    let second = layout.placements[1].imageFrame
    #expect(second == SceneRect(x: 180, y: 48, width: 100, height: 60))

    // A wheel step starts a glide; its first frame draws where it starts, at 2x, while it heads past 2x.
    let viewport = Viewport(size: ViewSize(width: 600, height: 300), backingScale: 1)
    var view = ViewCamera(Camera(scale: 2, offset: DevicePoint(x: -20, y: -10)))
    view.receive(.notch(factor: 1.2, at: ViewPoint(x: 300, y: 150)))
    let drawn = view.frame(at: MediaTime(seconds: 1), in: viewport, bounds: layout.bounds, cells: CellGrid(layout: layout))
    #expect(drawn == Camera(scale: 2, offset: DevicePoint(x: -20, y: -10)))
    #expect(view.target.scale > 2)
    #expect(MarkScale(covering: view.target.scale).value == 4)

    var overlay = MarkOverlay<MarkTileKey, MarkTileKey>()
    _ = overlay.accept(snapshot, fit: true)
    let plan = overlay.plan(camera: drawn, viewport: viewport)
    #expect(plan.camera == drawn)
    #expect(plan.projection == Projection(camera: drawn))
    #expect(plan.scale.value == 2)
    // M's pixel (10, 12) is scene (190, 60), N's point: both land on device (360, 110).
    let mPoint = plan.projection.deviceRect(of: SceneRect(x: second.minX + 10, y: second.minY + 12, width: 10, height: 0))
    let nPoint = plan.projection.deviceRect(of: SceneRect(x: 190, y: 60, width: 10, height: 0))
    #expect(mPoint == DeviceRect(x: 360, y: 110, width: 20, height: 0))
    #expect(nPoint == DeviceRect(x: 360, y: 110, width: 20, height: 0))
    #expect(plan.projection.deviceRect(of: second) == DeviceRect(x: 340, y: 86, width: 200, height: 120))
    // The view shows scene (10, 5) to (310, 155); the board ends at (280, 108).
    #expect(plan.projection.deviceRect(of: try #require(plan.boardInView)) == DeviceRect(x: 0, y: 0, width: 540, height: 206))
    // At 2x a cell is 480 / 2 = 240 scene pixels square: two cells, the one holding the view's centre
    // (160, 80) first.
    #expect(plan.cells == [MarkCell(column: 0, row: 0), MarkCell(column: 1, row: 0)])

    // Each tile is a 512 px bitmap, its 480 px cell with 16 px on every side: at 2x, 8 scene pixels.
    let requests = overlay.takeRequests(limit: 8)
    #expect(requests.map(\.key.cell) == plan.cells)
    #expect(requests.map(\.origin) == [ScenePoint(x: -8, y: -8), ScenePoint(x: 232, y: -8)])
    #expect(requests.map(\.scale) == [2, 2])
    #expect(requests.map(\.width) == [512, 512])
    #expect(requests.map(\.height) == [512, 512])
    for request in requests {
        #expect(request.marks.map(\.id.rawValue) == [m, n])
        #expect(request.layout.placements.map(\.imageFrame) == layout.placements.map(\.imageFrame))
    }

    // Painted and uploaded, the tiles are drawn at 2x.
    for request in requests {
        let kept = overlay.prepared(request.key, paint(request))
        #expect(kept)
    }
    overlay.uploadsCompleted(overlay.upload(while: { _ in true }) { $0 }, failure: nil)
    #expect(overlay.plan(camera: drawn, viewport: viewport).draws.map(\.key) == requests.map(\.key))
    let shown = try #require(overlay.displayed).number

    // Zoomed in to 3x, tiles are painted at 4x, where a cell is 120 across. Until a cell's own tile is
    // ready it draws the 2x tile that holds it, cut to the cell.
    let closer = Camera(scale: 3, offset: DevicePoint(x: -30, y: -15))
    let zooming = overlay.plan(camera: closer, viewport: viewport)
    #expect(zooming.scale.value == 4)
    #expect(zooming.cells == [MarkCell(column: 0, row: 0), MarkCell(column: 1, row: 0)])
    let holding = MarkTileKey(generation: shown, scale: MarkScale(covering: 2), cell: MarkCell(column: 0, row: 0))
    #expect(zooming.draws.map(\.key) == [holding, holding])
    #expect(zooming.draws.map(\.bitmap) == [SceneRect(x: -8, y: -8, width: 256, height: 256), SceneRect(x: -8, y: -8, width: 256, height: 256)])
    #expect(zooming.draws.map(\.square) == [SceneRect(x: 0, y: 0, width: 120, height: 120), SceneRect(x: 120, y: 0, width: 120, height: 120)])
    // Once its own tiles are ready, each cell draws its own.
    let sharp = settle(&overlay, camera: closer, viewport: viewport)
    #expect(sharp.draws.map(\.key) == zooming.cells.map { MarkTileKey(generation: shown, scale: MarkScale(covering: 4), cell: $0) })
    #expect(sharp.draws.map(\.square) == zooming.draws.map(\.square))
    // Zoomed out to 1x, the one cell, 480 across, draws the 2x tiles inside it, each in its own square.
    let wide = overlay.plan(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0)), viewport: viewport)
    #expect(wide.cells == [MarkCell(column: 0, row: 0)])
    #expect(wide.draws.map(\.key) == requests.map(\.key))
    #expect(wide.draws.map(\.square) == [SceneRect(x: 0, y: 0, width: 240, height: 240), SceneRect(x: 240, y: 0, width: 240, height: 240)])

    // The scale is the least power of two at or above the camera's, at most 32.
    #expect(MarkScale(covering: 2).value == 2)
    #expect(MarkScale(covering: 2.0000001).value == 4)
    #expect(MarkScale(covering: 0.4).value == 0.5)
    #expect(MarkScale(covering: 40).value == 32)
}

@Test("The pixels a frame cuts two mark tiles to meet along one line: squares that share an edge in the scene share its pixel, whatever the pan, so no pixel is drawn twice and none is left out")
func tileSquaresMeetAtOnePixel() {
    // At 1.5x tiles are painted at 2x, a cell 240 scene pixels across. Cell 1,0 covers scene x 240 to
    // 480 and y 0 to 240: device x 259.75 to 619.75 and y -30.75 to 329.25. A pixel is in when its
    // centre is: columns 260 to 619, rows 0 to 328.
    let projection = Projection(camera: Camera(scale: 1.5, offset: DevicePoint(x: -100.25, y: -30.75)))
    let half = MarkScale(covering: 1.5)
    #expect(half.value == 2)
    func pixels(_ projection: Projection, column: Int, row: Int = 0, at scale: MarkScale, width: Int = 800, height: Int = 400) -> DevicePixelRect {
        projection.devicePixels(of: MarkCell(column: column, row: row).square(at: scale), width: width, height: height)
    }
    #expect(pixels(projection, column: 1, at: half) == DevicePixelRect(left: 260, top: 0, right: 620, bottom: 329))
    #expect(pixels(projection, column: 0, at: half) == DevicePixelRect(left: 0, top: 0, right: 260, bottom: 329))
    // Cell 2,1 covers device x 619.75 to 979.75 and y 329.25 to 689.25: cut at the drawable's edges.
    #expect(pixels(projection, column: 2, row: 1, at: half) == DevicePixelRect(left: 620, top: 329, right: 800, bottom: 400))
    // Cell 3,0 starts at device x 979.75, past the drawable: no pixel.
    #expect(pixels(projection, column: 3, at: half).isEmpty)

    // The line between columns 3 and 4, scene x 960, lands half way through a device pixel.
    let tied = Projection(camera: Camera(scale: 1.1, offset: DevicePoint(x: -555.5, y: 0)))
    #expect(pixels(tied, column: 3, at: half).right == pixels(tied, column: 4, at: half).left)
    // It is device x 500.5, the centre of pixel 500, which the edge then covers: the column on the
    // right starts there.
    #expect([pixels(tied, column: 3, at: half).right, pixels(tied, column: 4, at: half).left] == [500, 500])
    // Panned by half a pixel, the line at scene x 720 is a hair past device x 791.5: pixel 791's
    // centre is left of it.
    let halfPixel = Projection(camera: Camera(scale: 1.1, offset: DevicePoint(x: -0.5, y: 0)))
    #expect([pixels(halfPixel, column: 2, at: half, width: 4000).right, pixels(halfPixel, column: 3, at: half, width: 4000).left] == [792, 792])
    // Panned by 1000, the line at scene x 960 is device x 56, between two pixels.
    let far = Projection(camera: Camera(scale: 1.1, offset: DevicePoint(x: -1000, y: 0)))
    #expect([pixels(far, column: 3, at: half).right, pixels(far, column: 4, at: half).left] == [56, 56])

    // Every pan from 0 to -1000 in steps of 0.05, across and down: each cell against the next, and
    // against the nearer of the two cells one scale finer that stand in for the next.
    let finer = MarkScale(covering: 2.2)
    #expect(finer.value == 4)
    var seams = 0
    var overlaps = 0
    var gaps = 0
    for step in 0..<20_000 {
        let pan = -Double(step) * 0.05
        let moving = Projection(camera: Camera(scale: 1.1, offset: DevicePoint(x: pan, y: pan)))
        for index in 0..<6 {
            let across = pixels(moving, column: index, at: half, width: 4000, height: 4000)
            let down = pixels(moving, column: 0, row: index, at: half, width: 4000, height: 4000)
            let nextAcross = [
                pixels(moving, column: index + 1, at: half, width: 4000, height: 4000).left,
                pixels(moving, column: 2 * index + 2, at: finer, width: 4000, height: 4000).left,
            ]
            let nextDown = [
                pixels(moving, column: 0, row: index + 1, at: half, width: 4000, height: 4000).top,
                pixels(moving, column: 0, row: 2 * index + 2, at: finer, width: 4000, height: 4000).top,
            ]
            for (end, start) in nextAcross.map({ (across.right, $0) }) + nextDown.map({ (down.bottom, $0) }) {
                seams += 1
                if end > start { overlaps += 1 } else if end < start { gaps += 1 }
            }
        }
    }
    #expect(seams == 480_000)
    #expect(overlaps == 0)
    #expect(gaps == 0)
}
