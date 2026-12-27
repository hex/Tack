import TackCore
@testable import TackViewer
import Testing

@Test("At distance 50 the smaller sideways offset wins unless covered")
func straightPictureStep() throws {
    let start = try placeFrame(45, 47, 10)
    let diagonal = try placeFrame(75, 87, 10)
    let straight = try placeFrame(95, 47, 10)
    let row = [start, diagonal, straight]
    #expect(PictureStep(row).neighbour(of: start.id, toward: .right) == straight.id)
    let cover = try placeFrame(95, 47, 40, placed: true)
    #expect(PictureStep([cover] + row).neighbour(of: start.id, toward: .right) == diagonal.id)
}

@Test("Two upper bands together hide a landing, a one pixel slit keeps it")
func jointPictureCover() throws {
    let start = try placeFrame(0, 0, 10)
    let near = try placeFrame(20, 0, 20)
    let left = try placeFrame(20, 48, 10), right = try placeFrame(30, 48, 10)
    let slit = try placeFrame(31, 48, 9)
    let covered = PictureStep([start, near, left, right])
    #expect(covered.neighbour(of: start.id, toward: .right) == left.id)
    let visible = PictureStep([start, near, left, slit])
    #expect(visible.neighbour(of: start.id, toward: .right) == near.id)
}

@Test("One arrow compares each other picture at most once, even near the last sheet pixel")
func pictureStepWork() throws {
    let end = SheetSize.maxSide
    let row = try (1...400).map { try placeFrame(end - $0 * 20, 0, 11) }
    let step = PictureStep(row)
    let result = step.search(from: row[399].id, toward: .right)
    #expect(result.id == row[398].id)
    #expect(result.compared == 399)
}
