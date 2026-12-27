import TackCore
import Testing

let transformSource = PixelSize(width: 6, height: 4)!
let middleCrop = PictureTransform.Crop(x: 1, y: 1, width: 4, height: 2)

func turnedCrop() throws -> PictureTransform {
    try PictureTransform(source: transformSource, crop: middleCrop, flipX: true, quarterTurns: 1, scale: 2)
}

@Test("A turn puts each corner at the top left once, and both mirrors act on the displayed axes")
func pictureOrientations() throws {
    let corners = [
        MarkPoint(x: 0, y: 0)!, MarkPoint(x: 6, y: 0)!,
        MarkPoint(x: 0, y: 4)!, MarkPoint(x: 6, y: 4)!,
    ]
    let orders = [[0, 1, 2, 3], [2, 0, 3, 1], [3, 2, 1, 0], [1, 3, 0, 2]]
    let origin = ScenePoint(x: 0, y: 0)
    for turns in 0...3 {
        for x in [false, true] {
            for y in [false, true] {
                let t = try PictureTransform(source: transformSource, flipX: x, flipY: y, quarterTurns: turns)
                let place = try TransformedPlace(t, at: origin)
                for point in [MarkPoint(x: 1.25, y: 2.75)!, MarkPoint(x: -3, y: 7)!] {
                    let scene = try #require(place.scenePoint(for: point))
                    #expect(place.nativePoint(for: scene) == point)
                }
                let mask = (x ? 1 : 0) + (y ? 2 : 0)
                for (i, index) in orders[turns].enumerated() {
                    let point = ScenePoint(x: i % 2 == 0 ? 0 : place.frame.maxX, y: i < 2 ? 0 : place.frame.maxY)
                    #expect(place.nativePoint(for: point) == corners[index ^ mask])
                }
            }
        }
    }
    for turns in [-1, 4] {
        #expect(throws: PictureTransform.Refusal.quarterTurns) {
            try PictureTransform(source: transformSource, quarterTurns: turns)
        }
    }
    let once = try PictureTransform(source: transformSource).turnedRight()
    #expect(once.mirroredHorizontally().flipY && !once.mirroredHorizontally().flipX)
    #expect(once.mirroredVertically().flipX && !once.mirroredVertically().flipY)
    #expect(once.turnedRight().turnedRight().turnedRight().isIdentity)
}

@Test("A cropped pixel centre maps both ways and independently rounded sides meet both far edges")
func transformedPixelCentre() throws {
    let t = try turnedCrop()
    let place = try TransformedPlace(t, at: ScenePoint(x: 10, y: 68))
    #expect(place.frame == SceneRect(x: 10, y: 68, width: 4, height: 8))
    let source = MarkPoint(x: 1.5, y: 1.5)!
    let sheet = ScenePoint(x: 13, y: 75)
    #expect(place.scenePoint(for: source) == sheet)
    #expect(place.nativePoint(for: sheet) == source)
    // Yellow, green, blue, red at the four output pixel centres in reading order.
    #expect(place.nativePoint(for: ScenePoint(x: 11, y: 69)) == MarkPoint(x: 4.5, y: 2.5))
    #expect(place.nativePoint(for: ScenePoint(x: 13, y: 69)) == MarkPoint(x: 4.5, y: 1.5))
    #expect(place.nativePoint(for: ScenePoint(x: 11, y: 75)) == MarkPoint(x: 1.5, y: 2.5))
    let small = try t.scaled(to: 0.5)
    #expect(small.displayed == SheetSize(width: 1, height: 2))
    let odd = try PictureTransform(source: transformSource, scale: 0.75)
    let other = try TransformedPlace(odd, at: place.frame.origin)
    let far = MarkPoint(x: 6, y: 4)!
    #expect(other.scenePoint(for: far) == ScenePoint(x: 15, y: 71))
    #expect(other.nativePoint(for: ScenePoint(x: 15, y: 71)) == far)
    #expect(other.nativeWidth(forSheetWidth: 5) == 6)
}

@Test("The upright note must fit both the source and the turned crop")
func turnedNoteFit() throws {
    let size = PixelSize(width: 300, height: 200)!
    let t = try PictureTransform(source: size, quarterTurns: 1)
    let place = try TransformedPlace(t, at: ScenePoint(x: 0, y: 0))
    let at = MarkPoint(x: 20, y: 0)!
    let box = TransformedPlace.NoteSize(width: 120, height: 60)
    #expect(place.noteFrame(for: box, at: at) == SceneRect(x: 110, y: 50, width: 120, height: 60))
    #expect(place.frame.maxX == 200)
    #expect(place.noteOrigin(for: box, centre: ScenePoint(x: 170, y: 80)) == at)
    #expect(place.fittingOrigin(for: box, at: at) == MarkPoint(x: 20, y: 30))
    let crop = PictureTransform.Crop(x: 0, y: 0, width: 300, height: 119)
    let narrow = try TransformedPlace(t.cropped(to: crop), at: place.frame.origin)
    #expect(narrow.fittingOrigin(for: box, at: at) == nil)
}
