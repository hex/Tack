import TackBench
import TackCore
import TackViewer
import Testing

/// 480 x 480 device pixels: one cell of marks at scale 1.
private let cellView = Viewport(size: ViewSize(width: 480, height: 480), backingScale: 1)
/// Two cells wide and one high at scale 1.
private let wideBoard = SceneBox(minX: 0, minY: 0, maxX: 960, maxY: 480)
/// Generation 9 at revision 2, ready in `cellView` for the camera at 1x from the board's corner.
private let certified = MarkStartCertificate(
    generation: 9, revision: Revision(2), viewport: cellView, camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0)))

private func tile(_ column: Int, _ row: Int, at scale: Double, generation: Int = 9) -> MarkTileKey {
    MarkTileKey(generation: generation, scale: MarkScale(covering: scale), cell: MarkCell(column: column, row: row))
}

/// The texture ready for `key`, by name.
private func textureID(_ key: MarkTileKey) -> String? {
    "generation \(key.generation), cell \(key.cell.column),\(key.cell.row) at \(key.scale.value)x"
}

private func box(_ minX: Double, _ minY: Double, _ maxX: Double, _ maxY: Double) -> SceneBox {
    SceneBox(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
}

private func pixels(_ left: Int, _ top: Int, _ right: Int, _ bottom: Int) -> DevicePixelRect {
    DevicePixelRect(left: left, top: top, right: right, bottom: bottom)
}

/// `key`'s tile as a frame encodes it: over `square`, its own cell's when nil, its bitmap where its cell
/// and scale place it, cut to `scissor`, from the texture ready for it.
private func drawn(_ key: MarkTileKey, over square: SceneRect? = nil, cutTo scissor: DevicePixelRect) -> EncodedMarkDraw<String> {
    EncodedMarkDraw(
        key: key, square: square ?? key.cell.square(at: key.scale), bitmap: key.cell.bitmap(at: key.scale), scissor: scissor,
        texture: textureID(key) ?? "")
}

/// What the certified marks make of a frame that drew `draws` at `camera`, displaying generation 9 at revision 2.
private func verify(
    _ draws: [EncodedMarkDraw<String>], at camera: Camera = certified.camera, level: MarkLevel = .full, board: SceneBox = wideBoard,
    displayed: (generation: Int, revision: Revision)? = (9, Revision(2)), isFirst: Bool = false,
    ready: (MarkTileKey) -> String? = textureID
) -> VerifiedMarks {
    certified.verify(
        EncodedMarks(camera: camera, level: level, displayed: displayed, draws: draws, isFirst: isFirst), board: board, ready: ready)
}

/// The one cell the certified camera shows, drawn whole.
private let whole = drawn(tile(0, 0, at: 1), cutTo: pixels(0, 0, 480, 480))
/// 240 device pixels to the right: cells 0,0 and 1,0 meet at pixel 240.
private let panned = Camera(scale: 1, offset: DevicePoint(x: -240, y: 0))
private let pannedLeft = drawn(tile(0, 0, at: 1), cutTo: pixels(0, 0, 240, 480))
private let pannedRight = drawn(tile(1, 0, at: 1), cutTo: pixels(240, 0, 480, 480))

@Test("Each tile's scissor is the pixels its square on the board in view projects to in the certified view: a drawable 479 pixels wide, a scissor one pixel off a shared edge and a tile drawn outside the board each make the run one that cannot count")
func encodedScissorMatchesGrid() {
    #expect(verify([whole]).fault == nil)
    #expect(verify([whole]).overlay.regions == [MarkRegion(rect: box(0, 0, 480, 480), sourceScale: 1)])
    #expect(verify([drawn(tile(0, 0, at: 1), cutTo: pixels(0, 0, 479, 480))]).fault
        == "the tile of cell 0,0 at 1.0x was cut to pixels (0, 0)-(479, 480), not (0, 0)-(480, 480) as its square on the board in view projects")
    #expect(verify([pannedLeft, pannedRight], at: panned).fault == nil)
    var gap = pannedRight
    gap.scissor = pixels(241, 0, 480, 480)
    #expect(verify([pannedLeft, gap], at: panned).fault
        == "the tile of cell 1,0 at 1.0x was cut to pixels (241, 0)-(480, 480), not (240, 0)-(480, 480) as its square on the board in view projects")
    // A board 400 scene pixels wide: the cell's scissor reaches past it, and the region stops at its edge.
    let narrow = verify([whole], board: box(0, 0, 400, 480))
    #expect(narrow.fault == nil)
    #expect(narrow.overlay.regions == [MarkRegion(rect: box(0, 0, 400, 480), sourceScale: 1)])
    // A board one cell wide: cell 1,0 lies outside it, and the frame needs no tile there.
    let outside = verify([pannedLeft, pannedRight], at: panned, board: box(0, 0, 480, 480))
    #expect(outside.fault == "the tile of cell 1,0 at 1.0x draws (480, 0)-(960, 480), which no cell the frame needs at 1.0x is drawn from")
    #expect(outside.overlay.regions == [MarkRegion(rect: box(240, 0, 480, 480), sourceScale: 1)])
}

@Test("Each tile is drawn from the texture ready for its key: another tile's texture, and a tile with none ready, make the run one that cannot count; a tile's texture is ready only once the frame that uploaded it completed")
func encodedTextureIsReady() throws {
    var swapped = whole
    swapped.texture = try #require(textureID(tile(1, 0, at: 1)))
    #expect(verify([swapped]).fault == "the tile of cell 0,0 at 1.0x was drawn from a texture other than the one ready for it")
    #expect(verify([whole], ready: { _ in nil }).fault == "the tile of cell 0,0 at 1.0x was drawn though no texture is ready for it")

    let folder = try TemporaryFolder()
    var overlay = TestOverlay()
    try markedBoard("r.tack", in: folder, overlay: &overlay)
    _ = overlay.plan(camera: restingCamera, viewport: smallView)
    let request = try #require(overlay.takeRequests(limit: .max).first)
    #expect(overlay.readyTexture(of: request.key) == nil)
    let kept = overlay.prepared(request.key, paint(request))
    #expect(kept)
    #expect(overlay.readyTexture(of: request.key) == nil)
    let uploaded = overlay.upload(while: { _ in true }) { $0 }
    #expect(uploaded == [request.key])
    #expect(overlay.readyTexture(of: request.key) == nil)
    overlay.uploadsCompleted(uploaded, failure: nil)
    #expect(overlay.readyTexture(of: request.key) == request.key)
}

@Test("Each tile's bitmap lies where its cell and scale place it and its cell holds the square drawn, the gutter left out; a coarser tile over a cell it holds and the finer tiles inside a cell pass, and a square no cell the frame needs asks for does not")
func encodedSourceFitsCell() {
    var shifted = whole
    shifted.bitmap = SceneRect(x: -15, y: -16, width: 512, height: 512)
    #expect(verify([shifted]).fault
        == "the tile of cell 0,0 at 1.0x was drawn over (-15, -16)-(497, 496), not (-16, -16)-(496, 496) where its cell and scale place its bitmap")
    var crossing = whole
    crossing.square = SceneRect(x: 0, y: 0, width: 490, height: 480)
    #expect(verify([crossing]).fault == "the tile of cell 0,0 at 1.0x draws (0, 0)-(490, 480), which its cell, (0, 0)-(480, 480), does not hold")

    // At 2x the view shows [0, 240) square, one cell at 2x.
    let twice = Camera(scale: 2, offset: DevicePoint(x: 0, y: 0))
    let cell = SceneRect(x: 0, y: 0, width: 240, height: 240)
    let parent = drawn(tile(0, 0, at: 1), over: cell, cutTo: pixels(0, 0, 480, 480))
    #expect(verify([parent], at: twice).fault == nil)
    #expect(verify([parent], at: twice).overlay.regions == [MarkRegion(rect: box(0, 0, 240, 240), sourceScale: 1)])
    let quarters = [
        drawn(tile(0, 0, at: 4), cutTo: pixels(0, 0, 240, 240)), drawn(tile(1, 0, at: 4), cutTo: pixels(240, 0, 480, 240)),
        drawn(tile(0, 1, at: 4), cutTo: pixels(0, 240, 240, 480)), drawn(tile(1, 1, at: 4), cutTo: pixels(240, 240, 480, 480)),
    ]
    #expect(verify(quarters, at: twice).fault == nil)
    #expect(verify(quarters, at: twice).overlay.regions == [
        MarkRegion(rect: box(0, 0, 120, 120), sourceScale: 4), MarkRegion(rect: box(120, 0, 240, 120), sourceScale: 4),
        MarkRegion(rect: box(0, 120, 120, 240), sourceScale: 4), MarkRegion(rect: box(120, 120, 240, 240), sourceScale: 4),
    ])
    var stray = parent
    stray.square = SceneRect(x: 120, y: 0, width: 240, height: 240)
    stray.scissor = pixels(240, 0, 480, 480)
    #expect(verify([stray], at: twice).fault == "the tile of cell 0,0 at 1.0x draws (120, 0)-(360, 240), which no cell the frame needs at 2.0x is drawn from")
}

@Test("Each tile is of the generation certified, displayed at the revision certified: a tile of another generation beside a valid one, and a displayed set of another generation or revision, make the run one that cannot count")
func encodedGenerationMatches() {
    let stale = drawn(tile(1, 0, at: 1, generation: 8), cutTo: pixels(240, 0, 480, 480))
    #expect(verify([pannedLeft, stale], at: panned).fault == "the tile of cell 1,0 at 1.0x is of generation 8, and the path's marks are generation 9")
    #expect(verify([whole], displayed: (9, Revision(3))).fault
        == "window 1 displayed marks of generation 9 at revision 3, not generation 9 at revision 2, whose tiles were ready")
    #expect(verify([whole], displayed: (10, Revision(2))).fault
        == "window 1 displayed marks of generation 10 at revision 2, not generation 9 at revision 2, whose tiles were ready")
    #expect(verify([whole]).fault == nil)
}

@Test("The log keeps one region for each tile drawn, in order: the same tile drawn twice is two regions, a tile cut to no pixel is none, each keeps its tile's scale, and a frame that drew none still names the revision displayed")
func encodedRegionsPreserveDraws() {
    let once = MarkRegion(rect: box(0, 0, 480, 480), sourceScale: 1)
    #expect(verify([whole, whole]).overlay == OverlayFrame(displayedRevision: .revision(2), completion: .pending, regions: [once, once]))
    #expect(verify([whole, whole]).fault == nil)
    // At 0.5x from 479.75 device pixels right, cell 0,0 ends a quarter pixel into the view and covers no pixel's centre.
    let sliver = Camera(scale: 0.5, offset: DevicePoint(x: -479.75, y: 0))
    let draws = [drawn(tile(0, 0, at: 0.5), cutTo: pixels(0, 0, 0, 480)), drawn(tile(1, 0, at: 0.5), cutTo: pixels(0, 0, 480, 480))]
    let cut = verify(draws, at: sliver, board: box(0, 0, 1920, 480))
    #expect(cut.fault == nil)
    #expect(cut.overlay.regions == [MarkRegion(rect: box(960, 0, 1919.5, 480), sourceScale: 0.5)])
    #expect(verify([]).overlay == OverlayFrame(displayedRevision: .revision(2), completion: .pending, regions: []))
    #expect(verify([], displayed: nil).overlay == OverlayFrame(displayedRevision: DisplayedRevision.none, completion: .pending, regions: []))
}

/// A frame of `window` at update 7, its marks pending, its handlers not yet run.
private func logged(window: Int) -> FrameRecord {
    FrameRecord(
        window: window, update: 7, target: 10, presentation: 10, callback: 10, encodeStart: 10, encodeEnd: 10, presentReturned: 10,
        presented: nil, gpuStart: nil, gpuEnd: nil, resumed: false, scale: 1, offsetX: 0, offsetY: 0, placements: 1, visible: 1,
        drawn: 1, sharp: 1, labelsVisible: 1, labelsDrawn: 1, uploads: 0, uploadBytes: 0, allocated: 0, moving: false,
        overlay: OverlayFrame(displayedRevision: .revision(2), completion: .pending, regions: []))
}

@Test("What a frame's handlers bring joins the frame of their window and update, whether they run before it is logged or after, in either order across two windows at one update; a failure stays when a success follows")
func completionJoinsWindowUpdate() {
    var frames: [FrameRecord] = []
    var join = FrameJoin()
    // Window 2's handlers run before either window's frame is logged.
    join.completed(window: 2, update: 7, start: 1, end: 2, succeeded: false, in: &frames)
    join.presented(window: 2, update: 7, at: 1.5, in: &frames)
    join.record(logged(window: 1), in: &frames)
    join.record(logged(window: 2), in: &frames)
    #expect(frames.map(\.window) == [1, 2])
    #expect(frames.map(\.presented) == [nil, 1.5])
    #expect(frames.map(\.gpuEnd) == [nil, 2])
    #expect(frames.map { $0.overlay?.completion } == [.pending, .failed])
    join.completed(window: 1, update: 7, start: 3, end: 4, succeeded: true, in: &frames)
    join.presented(window: 1, update: 7, at: 3.5, in: &frames)
    #expect(frames.map(\.presented) == [3.5, 1.5])
    #expect(frames.map(\.gpuStart) == [3, 1])
    #expect(frames.map { $0.overlay?.completion } == [.succeeded, .failed])
    join.completed(window: 2, update: 7, start: 5, end: 6, succeeded: true, in: &frames)
    #expect(frames.map { $0.overlay?.completion } == [.succeeded, .failed])
    // A frame with no record of its marks takes its GPU times all the same.
    var plain = logged(window: 3)
    plain.overlay = nil
    join.record(plain, in: &frames)
    join.completed(window: 3, update: 7, start: 7, end: 8, succeeded: true, in: &frames)
    #expect(frames[2].gpuEnd == 8)
    #expect(frames[2].overlay == nil)
}

@Test("The path's first frame draws the camera certified, as its screen shows it: for c in a view 600 x 300 at 1x from (20, 102), one more device pixel of pan makes the run one that cannot count though the cells are the same; b's and c's jumps draw the camera certified")
func firstEncodedCameraMatchesCertificate() {
    let view = Viewport(size: ViewSize(width: 600, height: 300), backingScale: 1)
    let start = Camera(scale: 1, offset: DevicePoint(x: 20, y: 102))
    let certificate = MarkStartCertificate(generation: 9, revision: Revision(2), viewport: view, camera: start)
    func fault(at camera: Camera, isFirst: Bool) -> String? {
        certificate.verify(
            EncodedMarks<String>(camera: camera, level: .full, displayed: (9, Revision(2)), draws: [], isFirst: isFirst),
            board: box(0, 0, 960, 480), ready: textureID
        ).fault
    }
    let queued = Camera(scale: 1, offset: DevicePoint(x: 21, y: 102))
    #expect(fault(at: start, isFirst: true) == nil)
    #expect(fault(at: queued, isFirst: true)
        == "the path's first frame drew its camera at 1x from (21, 102), not 1x from (20, 102) as when its marks were ready")
    #expect(fault(at: queued, isFirst: false) == nil)

    // The frame after a jump draws the jump's camera: b's and c's, on a board of one 100 x 60 panel.
    let layout = BoardLayout(board: Board.empty.appending(
        Round(id: .generate(), columns: ColumnCount(1)!, panels: [Panel(
            id: .generate(), label: "L",
            image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "b", count: 64))!, fileExtension: "png")!,
            size: PixelSize(width: 100, height: 60)!)])!))
    let jumps = [BenchJump.coldPan(bounds: layout.bounds), BenchJump.farRow(lastImage: layout.placements[0].imageFrame, viewport: view)]
    for jump in jumps {
        var camera = ViewCamera(.fitting(layout.bounds, in: view))
        camera.jump(to: jump)
        let drawn = camera.frame(at: MediaTime(seconds: 100), in: view, bounds: layout.bounds, cells: CellGrid(layout: layout))
        #expect(Projection(camera: drawn) == Projection(camera: jump))
    }
}
