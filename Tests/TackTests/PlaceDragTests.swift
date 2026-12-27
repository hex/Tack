import TackCore
import TackViewer
import Testing

func placeFrame(_ x: Int, _ y: Int, _ width: Int, _ height: Int = 10, band: Int = 48, placed: Bool = false) throws -> PictureFrame {
    try PictureFrame(id: .generate(), x: x, y: y, width: width, height: height, band: band, placed: placed)
}

@Test("The last legal origin leaves room for both the picture and its band")
func lastBandOrigin() throws {
    let limit = SheetSize.maxSide
    let size = SheetSize(width: 200, height: 100)!
    let last = try SheetPosition(x: limit - 200, y: limit - 148, image: size, band: 48)
    #expect(last.x == 9007199254740791)
    let rounded = try SheetPosition(rounding: ScenePoint(x: 0.5, y: 1.49), image: size, band: 48)
    #expect(rounded.x == 1)
    #expect(rounded.y == 1)
    #expect(throws: SheetPosition.Refusal.origin(.x, maximum: 9007199254740791)) {
        try SheetPosition(x: 9007199254740991, y: 0, image: size, band: 48)
    }
    #expect(throws: SheetPosition.Refusal.origin(.y, maximum: limit - 148)) {
        try SheetPosition(x: 0, y: Int.max, image: size, band: 48)
    }
    #expect(throws: SheetPosition.Refusal.size) {
        try SheetPosition(x: 0, y: 0, image: size, band: Int.max)
    }
}

@Test("One rounded step slides the whole selection along zero, and a number typed that would take one of them over it is refused with the least that fits")
func onePlacementStep() throws {
    let a = try placeFrame(0, 0, 200), b = try placeFrame(280, 0, 200)
    let drag = try #require(PlaceDrag([a, b], lead: b.id))
    let moved = try drag.move(by: SceneVector(dx: -5, dy: 2.5))
    #expect(moved.positions[a.id]?.x == 0)
    #expect(moved.positions[b.id]?.x == 280)
    #expect(moved.positions[a.id]?.y == 3)
    #expect(moved.positions[b.id]?.y == 3)
    let least = SheetPosition.Refusal.origin(.x, minimum: 280, maximum: 9007199254740791)
    #expect(throws: least) { try drag.move(x: 275, y: 3) }
    #expect(least.message == "All the pictures selected must fit between 0 and 9007199254740991 on each axis. "
        + "Enter a whole number from 280 to 9007199254740791 for X.")
    #expect(try drag.move(x: 280, y: 3).positions == moved.positions)
    let idle = try drag.move(by: SceneVector(dx: -5, dy: 0.49))
    #expect(idle.positions.isEmpty)
    let single = try #require(PlaceDrag([b], lead: b.id))
    let left = try single.move(by: SceneVector(dx: -2.5, dy: 0))
    #expect(left.positions[b.id]?.x == 277)
}

@Test("A blocked snap shows no guide, while a six point tie goes by reading order")
func heldPlacementSnap() throws {
    let a = try placeFrame(0, 0, 20)
    let first = try placeFrame(15, 23, 20), second = try placeFrame(40, 17, 20)
    let drag = try #require(PlaceDrag([a], lead: a.id, visible: [first, second]))
    let step = SceneVector(dx: 1, dy: 10)
    let moved = try drag.move(by: step, viewPointsPerPixel: 1)
    #expect(moved.positions[a.id]?.x == 0)
    #expect(moved.horizontal == nil)
    #expect(moved.positions[a.id]?.y == 13)
    #expect(moved.vertical?.target == first.id)
    let zoomed = try drag.move(by: step, viewPointsPerPixel: 2)
    #expect(zoomed.positions[a.id]?.x == 1)
    #expect(zoomed.vertical?.target == first.id)
    let click = try drag.move(by: SceneVector(dx: 0.2, dy: 0), viewPointsPerPixel: 1)
    #expect(click.positions.isEmpty)
    #expect(click.horizontal == nil)
    #expect(click.vertical == nil)
    let free = try drag.move(by: step)
    #expect(free.positions[a.id]?.y == 10)
}
