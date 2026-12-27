import TackCore
import TackViewer
import Testing

@Test("Project on the original diagonal, including a sideways drag")
func scaleOnDiagonal() throws {
    let picture = try PictureTransform(source: transformSource)
    let drag = ScaleDrag(picture)
    let twice = try drag.move(fromOpposite: ViewVector(dx: 12, dy: 8), viewPointsPerPixel: 1)
    #expect(twice.scale == 2)
    let typed = try drag.typed("2,0")
    #expect(twice == typed)
    let off = try drag.move(fromOpposite: ViewVector(dx: 16, dy: 2), viewPointsPerPixel: 1)
    #expect(off == twice)
    let half = try ScaleDrag(twice).move(fromOpposite: ViewVector(dx: 12, dy: 8), viewPointsPerPixel: 2)
    #expect(half == picture)
    #expect(throws: PictureTransform.Refusal.self) {
        try drag.move(fromOpposite: ViewVector(dx: -4, dy: 6), viewPointsPerPixel: 1)
    }
}

@Test("A rounded side must fit, and matching uses the turned width")
func scaleLimitsAndMatch() throws {
    let one = try PictureTransform(source: PixelSize(width: 1, height: 1)!)
    for scale in [0.49, 65537, Double.infinity, Double.greatestFiniteMagnitude] {
        #expect(throws: PictureTransform.Refusal.self) { try one.scaled(to: scale) }
    }
    let largest = try one.scaled(to: 65536)
    #expect(largest.displayed.width == 65536)
    #expect(throws: PictureTransform.Refusal.scale) { try one.scaled(to: 65536.5) }
    let small = try one.scaled(to: 0.5)
    #expect(small.displayed == SheetSize(width: 1, height: 1))
    // At 3200% its corner is brought back to five points short each way, which is within half a pixel. Farther in nothing would be left.
    let back = try? ScaleDrag(small).move(fromOpposite: ViewVector(dx: 27, dy: 27), viewPointsPerPixel: 32)
    #expect(back == small)
    #expect(throws: PictureTransform.Refusal.scale) {
        try ScaleDrag(small).move(fromOpposite: ViewVector(dx: 15, dy: 15), viewPointsPerPixel: 32)
    }
    let lead = try PictureTransform(source: PixelSize(width: 200, height: 100)!)
    let target = try PictureTransform(source: PixelSize(width: 100, height: 50)!, quarterTurns: 1)
    let matched = try target.matching(.width, of: lead)
    #expect(matched.scale == 4)
    #expect(matched.displayed == SheetSize(width: 200, height: 400))
    #expect(matched.reset().displayed == SheetSize(width: 100, height: 50))
    #expect(matched.reset().isIdentity)
}
