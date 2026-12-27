@testable import TackCore
@testable import TackViewer
import Testing

@Test("Option recomputes from the same press. Cancellation consumes release")
func frozenPlaceGesture() throws -> Void {
    let board = try transformBoard([30, 30], height: 30)
    let ids = try board.onDisk.panels.map(\.id)
    try #require(try board.edit(at: 7, #"{"op":"place","id":"\#(ids[0])","position":[45,0]}"#,
                               #"{"op":"place","id":"\#(ids[1])","position":[100,0]}"#).status == 0)
    let sheet = try board.onDisk.sheets[0]
    var gesture = try #require(PlaceGesture(on: sheet, selected: [ids[0]], lead: ids[0]))
    let delta = SceneVector(dx: 20, dy: 0)
    try gesture.move(by: delta, option: true, viewPointsPerPixel: 1)
    #expect(gesture.preview?.placements[0].imageFrame.minX == 70)
    #expect(gesture.horizontal?.target == ids[1])
    try gesture.move(by: delta, option: false, viewPointsPerPixel: 1)
    #expect(gesture.preview?.placements[0].imageFrame.minX == 65)
    #expect(gesture.horizontal == nil)
    gesture.cancel()
    let ignored = gesture.release()
    #expect(ignored == nil)
    #expect(try board.onDisk.revision.value == 8)
}

@Test("A covered left edge at 100 cannot beat the visible edge at 103")
func partiallyCoveredSnap() throws -> Void {
    let board = try transformBoard([30, 30, 13], height: 30)
    let ids = try board.onDisk.panels.map(\.id)
    let ops = zip(ids, [45, 100, 90]).map { id, x in
        #"{"op":"place","id":"\#(id)","position":[\#(x),0]}"#
    }
    try #require(try board.edit(at: 7, ops[0], ops[1], ops[2]).status == 0)
    let sheet = try board.onDisk.sheets[0]
    var gesture = try #require(PlaceGesture(on: sheet, selected: [ids[0]], lead: ids[0]))
    try gesture.move(by: SceneVector(dx: 24, dy: 0), option: true, viewPointsPerPixel: 1)
    #expect(gesture.preview?.placements[0].imageFrame.minX == 73)
    #expect(gesture.horizontal?.target == ids[2])
}

@Test("A press three points off centre scales one picture. Equal rounded widths keep the old scale")
func offsetScaleGesture() throws -> Void {
    let board = try transformBoard([6], height: 4)
    let sheet = try board.onDisk.sheets[0]
    let id = sheet.rounds[0].panels[0].id
    var gesture = try #require(ScaleGesture(on: sheet, picture: id, pointer: ViewPoint(x: 9, y: 4), handle: ViewPoint(x: 6, y: 4)))
    try gesture.move(to: ViewPoint(x: 15, y: 8), opposite: ViewPoint(x: 0, y: 0), viewPointsPerPixel: 1)
    #expect(gesture.preview?.placements[0].panel.transform.scale == 2)
    try gesture.move(to: ViewPoint(x: 27, y: 16), opposite: ViewPoint(x: 0, y: 0), viewPointsPerPixel: 2)
    #expect(gesture.preview?.placements[0].panel.transform.scale == 2)
    #expect(gesture.preview?.placements[0].imageFrame.size == SceneSize(width: 12, height: 8))
    let change = gesture.release()
    #expect(change != nil)
    let again = gesture.release()
    #expect(again == nil)

    let pair = try transformBoard([3, 3], height: 6, revision: 6)
    let ids = try pair.onDisk.panels.map(\.id)
    try #require(try pair.edit(at: 6, #"{"op":"transform","id":"\#(ids[1])","scale":1.1}"#).status == 0)
    let seven = try pair.onDisk
    let match = try PictureAdjustment.match(.width).change(
        on: seven.sheets[0], laidOut: BoardLayout(seven.sheets[0]), selected: Set(ids), lead: ids[0])?.change
    #expect(match == nil && seven.panels[1].transform.displayed.height == 7)
    #expect(try pair.onDisk.revision.value == 7)
}

@Test("Crop release keeps a proposal. Key loss rolls back only the second drag and Apply writes once")
func heldCropSession() throws -> Void {
    let board = try transformBoard([6], height: 4)
    let id = try board.onDisk.panels[0].id
    try #require(try board.edit(at: 7, #"{"op":"place","id":"\#(id)","position":[10,20]}"#).status == 0)
    let pose = #"{"op":"transform","id":"\#(id)","crop":[1,1,4,2],"flipX":true,"quarterTurns":1,"scale":2}"#
    try #require(try board.edit(at: 8, pose).status == 0)
    let sheet = try board.onDisk.sheets[0]
    var crop = try #require(CropSession(on: sheet, picture: id))
    let origin = ViewPoint(x: 10, y: 68)
    crop.begin(.bottom, pointer: ViewPoint(x: 12, y: 79), handle: ViewPoint(x: 12, y: 76))
    try crop.move(to: ViewPoint(x: 12, y: 81), imageOrigin: origin, viewPointsPerPixel: 1)
    crop.release()
    let expanded = PictureTransform.Crop(x: 0, y: 1, width: 5, height: 2)
    #expect(crop.proposed.crop == expanded)
    let changed = try crop.nudge(.down, handle: .bottom)
    #expect(!changed)
    crop.begin(.bottom, pointer: ViewPoint(x: 12, y: 78), handle: ViewPoint(x: 12, y: 78))
    try crop.move(to: ViewPoint(x: 12, y: 74), imageOrigin: origin, viewPointsPerPixel: 1)
    #expect(crop.proposed.crop != expanded)
    crop.keyLost()
    crop.release()
    #expect(crop.proposed.crop == expanded)
    #expect(try board.onDisk.revision.value == 9)
    let request = crop.apply()
    let duplicate = crop.apply()
    #expect(duplicate == nil)
    var actual: PictureChange?
    let ten = try board.opened.make(try #require(request), in: board.identity) { actual = $0 }
    #expect(ten.revision.value == 10 && ten.panels[0].transform.crop == expanded)
    let eleven = try board.opened.make(.picture(try #require(actual).reversed), in: board.identity)
    #expect(eleven.revision.value == 11 && eleven.panels[0].transform.crop == .init(x: 1, y: 1, width: 4, height: 2))
}

@Test("A placed crop keeps its image on the sheet, also turned or mirrored. Undo and widening each put the band back")
func placedCropEdges() throws {
    let grid = try transformBoard([200], height: 100).onDisk.sheets[0]
    let panel = grid.rounds[0].panels[0]
    func check(_ display: PictureTransform, left: Int, top: Int, right: Int, bottom: Int, x: Int, y: Int) throws {
        let start = try SheetPosition(x: 40, y: 60, image: display.displayed, band: 48)
        let put = try #require(PictureChange(on: grid, lead: panel.id, positions: [panel.id: start], transforms: [panel.id: display]))
        let sheet = try #require(put.made(on: grid))
        var crop = try #require(CropSession(on: sheet, picture: panel.id))
        try crop.typed(left: left, top: top, right: right, bottom: bottom)
        let cropped = crop.apply()
        let change = try #require(cropped)
        let result = try #require(change.made(on: sheet))
        let placed = result.rounds[0].panels[0]
        #expect(placed.position?.x == x && placed.position?.y == y)
        #expect(placed.transform == crop.proposed && placed.transform != display)
        #expect(change.reversed.made(on: result) == sheet)
        var widen = try #require(CropSession(on: result, picture: panel.id))
        try widen.typed(left: 0, top: 0, right: 200, bottom: 100)
        let widened = widen.apply()
        let whole = try #require(widened)
        #expect(whole.made(on: result) == sheet)
    }
    try check(panel.transform, left: 20, top: 10, right: 200, bottom: 100, x: 60, y: 70)
    let mirror = panel.transform.mirroredHorizontally()
    try check(mirror, left: 20, top: 10, right: 200, bottom: 100, x: 40, y: 70)
    try check(mirror, left: 0, top: 0, right: 180, bottom: 100, x: 60, y: 60)
    try check(panel.transform.turnedRight().scaled(to: 0.5), left: 21, top: 0, right: 200, bottom: 89, x: 46, y: 71)
}

@Test("A shorter band leaves the image at the same height. Widening past the sheet edge is refused")
func placedCropBand() throws {
    let grid = try transformBoard([1200], height: 100).onDisk.sheets[0]
    let panel = grid.rounds[0].panels[0]
    let start = try SheetPosition(x: 20, y: 30, image: panel.transform.displayed, band: 100)
    let put = try #require(PictureChange(on: grid, lead: panel.id, positions: [panel.id: start]))
    let sheet = try #require(put.made(on: grid))
    var crop = try #require(CropSession(on: sheet, picture: panel.id))
    try crop.typed(left: 600, top: 0, right: 1200, bottom: 100)
    let cropped = crop.apply()
    let change = try #require(cropped)
    let result = try #require(change.made(on: sheet))
    let place = BoardLayout(result).placements[0]
    #expect(place.labelFrame.minX == 620 && place.labelFrame.minY == 80 && place.imageFrame.minY == 130)
    let edge = try SheetPosition(x: 0, y: 80, image: place.panel.transform.displayed, band: 50)
    let move = try #require(PictureChange(on: result, lead: panel.id, positions: [panel.id: edge]))
    let moved = try #require(move.made(on: result))
    var widen = try #require(CropSession(on: moved, picture: panel.id))
    #expect(throws: SheetFrames.Refusal.self) { try widen.typed(left: 0, top: 0, right: 1200, bottom: 100) }
    let refused = widen.apply()
    #expect(refused == nil)
}
