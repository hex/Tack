import TackCore
import Testing

@Test("The upper picture hides the lower line, including its hit, until it moves")
func coveredInk() throws {
    let size = SheetSize(width: 6, height: 4)!
    let a = try SheetFrames.Frame(id: .generate(), x: 10, y: 20, image: size, band: 48)
    let b = try SheetFrames.Frame(id: .generate(), x: 10, y: 20, image: size, band: 48)
    let hit = ScenePoint(x: 12, y: 69)
    let stacked = ExposedRegion.visible(in: [a, b])
    #expect(stacked[a.id]?.image.isHidden == true)
    #expect(stacked[a.id]?.band.isHidden == true)
    #expect(stacked[b.id]?.image.contains(hit) == true)
    let moved = try SheetFrames.Frame(id: b.id, x: 30, y: 20, image: size, band: 48)
    let apart = ExposedRegion.visible(in: [a, moved])
    #expect(apart[a.id]?.image.isWhole == true)
    #expect(apart[a.id]?.image.contains(hit) == true)
    #expect(ExposedRegion.visible(in: [moved, a]) == apart)
    #expect(ExposedRegion.visible(in: [a])[a.id]?.image == apart[a.id]?.image)
}

@Test("Two blank bands leave a one-pixel slit and the lower label remains reachable")
func bandSlit() throws {
    let a = try SheetFrames.Frame(id: .generate(), x: 0, y: 0, image: SheetSize(width: 20, height: 10)!, band: 48)
    let left = try SheetFrames.Frame(id: .generate(), x: 0, y: 48, image: SheetSize(width: 10, height: 2)!, band: 48)
    let right = try SheetFrames.Frame(id: .generate(), x: 11, y: 48, image: SheetSize(width: 9, height: 2)!, band: 48)
    let lower = try #require(ExposedRegion.visible(in: [a, left, right])[a.id])
    #expect(lower.band.isWhole)
    #expect(lower.image.rectangles == [SceneRect(x: 10, y: 48, width: 1, height: 10)])
    #expect(lower.image.contains(ScenePoint(x: 10, y: 48)))
    #expect(!lower.image.contains(ScenePoint(x: 11, y: 48)))
    #expect(!lower.image.intersects(SceneRect(x: 0, y: 48, width: 10, height: 10)))
    #expect(lower.image.intersects(SceneRect(x: 9, y: 50, width: 2, height: 1)))
}

@Test("A raised picture splits both the image and the label below it")
func splitExposure() throws {
    let a = try SheetFrames.Frame(id: .generate(), x: 0, y: 0, image: SheetSize(width: 8, height: 6)!, band: 2)
    let b = try SheetFrames.Frame(id: .generate(), x: 2, y: 1, image: SheetSize(width: 4, height: 2)!, band: 1)
    let lower = try #require(ExposedRegion.visible(in: [a, b])[a.id])
    #expect(lower.band.rectangles == [
        SceneRect(x: 0, y: 0, width: 8, height: 1),
        SceneRect(x: 0, y: 1, width: 2, height: 1),
        SceneRect(x: 6, y: 1, width: 2, height: 1),
    ])
    #expect(lower.image.rectangles == [
        SceneRect(x: 0, y: 2, width: 2, height: 2),
        SceneRect(x: 6, y: 2, width: 2, height: 2),
        SceneRect(x: 0, y: 4, width: 8, height: 4),
    ])
}
