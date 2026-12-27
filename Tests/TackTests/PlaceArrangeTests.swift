import TackCore
import TackViewer
import Testing

@Test("Spacing fixes both ends, snapping and lining up use image edges")
func spaceAndSnapPictures() throws {
    let a = try placeFrame(0, 0, 20), b = try placeFrame(30, 0, 30), c = try placeFrame(100, 0, 40)
    let spaced = try PlaceArrange.distribute([a, b, c], along: .across)
    #expect(spaced.count == 1)
    #expect(spaced[b.id]?.x == 45)
    let middle = try placeFrame(45, 0, 30)
    let drag = try #require(PlaceDrag([middle], lead: middle.id, visible: [a, c]))
    let snapped = try drag.move(by: SceneVector(dx: 20, dy: 0), viewPointsPerPixel: 1)
    #expect(snapped.positions[middle.id]?.x == 70)
    #expect(snapped.horizontal?.movingEdge == .right)
    #expect(snapped.horizontal?.targetEdge == .left)
    #expect(snapped.horizontal?.target == c.id)
    let aligned = try PlaceArrange.align([a, b, c], to: c.id, edge: .right)
    #expect(aligned[a.id]?.x == 120)
    #expect(aligned[b.id]?.x == 110)
    #expect(aligned[c.id] == nil)
}

@Test("A half gap rounds up below unequal bands and impossible arrangements refuse")
func verticalPictureGaps() throws {
    let a = try placeFrame(0, 0, 20), b = try placeFrame(0, 0, 20, band: 60)
    let c = try placeFrame(0, 41, 20)
    // Image tops 48, 60, 89. The two gaps share 21 pixels. The middle top rounds from 68.5 to 69.
    let spaced = try PlaceArrange.distribute([c, b, a], along: .down)
    #expect(spaced[b.id]?.y == 9)
    #expect(throws: PlaceArrange.Refusal.self) { try PlaceArrange.align([a, b], to: a.id, edge: .top) }
    #expect(throws: PlaceArrange.Refusal.overlap) { try PlaceArrange.distribute([a, b, c], along: .across) }
}
