import TackCore
import TackViewer
import Testing

@Test("The bottom handle moves native left with the arrow or the pointer on a frozen crop")
func turnedCropEdges() throws {
    let t = try turnedCrop()
    let drag = CropDrag(t, handle: .bottom)
    let origin = ViewPoint(x: 20, y: 40)
    let expanded = try drag.move(to: ViewPoint(x: 24, y: 60), imageOrigin: origin, viewPointsPerPixel: 2)
    #expect(expanded.crop == PictureTransform.Crop(x: 0, y: 1, width: 5, height: 2))
    let key = try drag.nudge(.down)
    #expect(key == expanded)
    let tangent = try drag.nudge(.right)
    #expect(tangent == nil)
    let typed = try drag.typed(left: 0, top: 1, right: 5, bottom: 3)
    #expect(typed == expanded)
    let half = try drag.move(to: ViewPoint(x: 24, y: 54), imageOrigin: origin, viewPointsPerPixel: 2)
    #expect(half.crop.x == 2)
    #expect(t.crop == middleCrop)
}

@Test("A corner cannot cross either opposite edge, and a full crop is omitted")
func cropCornerLimits() throws {
    let drag = CropDrag(try turnedCrop(), handle: .bottomRight)
    let pinched = try drag.move(to: ViewPoint(x: -100, y: -100), imageOrigin: ViewPoint(x: 0, y: 0), viewPointsPerPixel: 1)
    #expect(pinched.crop == PictureTransform.Crop(x: 4, y: 2, width: 1, height: 1))
    let full = try drag.typed(left: 0, top: 0, right: 6, bottom: 4)
    #expect(full.storedCrop == nil)
    #expect(throws: PictureTransform.Refusal.self) { try drag.typed(left: Int.min, top: 0, right: Int.max, bottom: 4) }
    #expect(throws: PictureTransform.Refusal.self) {
        try full.cropped(to: PictureTransform.Crop(x: 1, y: 1, width: Int.max, height: 1))
    }
}

/// Left, top, right and bottom of the crop that `session` has by now, in pixels of the image.
private func edges(_ session: CropSession) -> [Int] {
    let crop = session.proposed.crop
    return [crop.x, crop.y, crop.x + crop.width, crop.y + crop.height]
}

@Test("A second drag goes on from where the first left the edge, on the picture as the board shows it until the crop is applied")
func secondCropDrag() throws {
    let board = try CommentedBoard("A")
    let a = try board.picture("A")
    func drag(_ handle: CropDrag.Handle, from start: ViewPoint, to end: ViewPoint, in session: inout CropSession) throws {
        // Pressed three points off its middle, which the drag keeps.
        session.begin(handle, pointer: ViewPoint(x: start.x + 3, y: start.y), handle: start)
        try session.move(to: ViewPoint(x: end.x + 3, y: end.y), imageOrigin: ViewPoint(x: 0, y: 48), viewPointsPerPixel: 1)
        session.release()
    }
    var session = try #require(CropSession(on: try board.onDisk.sheets[0], picture: a))
    try drag(.left, from: ViewPoint(x: 0, y: 98), to: ViewPoint(x: 20, y: 98), in: &session)
    #expect(edges(session) == [20, 0, 200, 100])
    try drag(.left, from: ViewPoint(x: 20, y: 98), to: ViewPoint(x: 30, y: 98), in: &session)
    #expect(edges(session) == [30, 0, 200, 100])
    try drag(.topLeft, from: ViewPoint(x: 30, y: 48), to: ViewPoint(x: 10, y: 60), in: &session)
    #expect(edges(session) == [10, 12, 200, 100])

    // Turned right, its left side is the bottom of the image.
    try #require(try board.edit(at: 1, #"{"op":"transform","id":"\#(a)","quarterTurns":1}"#).status == 0)
    var turned = try #require(CropSession(on: try board.onDisk.sheets[0], picture: a))
    try drag(.left, from: ViewPoint(x: 0, y: 148), to: ViewPoint(x: 10, y: 148), in: &turned)
    #expect(edges(turned) == [0, 0, 200, 90])
    try drag(.left, from: ViewPoint(x: 10, y: 148), to: ViewPoint(x: 24, y: 148), in: &turned)
    #expect(edges(turned) == [0, 0, 200, 76])
}
