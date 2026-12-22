import Foundation
import TackViewer
import Testing

@Test("Images dragged over the blank board get a slot each, in order and inside the space given, and the 18 tiles are shared out evenly, the first slots taking those left over; past 18 images each has one tile", arguments: [
    (1, [18]), (2, [9, 9]), (3, [6, 6, 6]), (5, [4, 4, 4, 3, 3]),
    (18, Array(repeating: 1, count: 18)), (19, Array(repeating: 1, count: 19)), (300, Array(repeating: 1, count: 300)),
])
func mosaicSlotsTakeTheTiles(images: Int, tiles: [Int]) {
    let size = CGSize(width: 1152, height: 431)
    let slots = Mosaic.slots(for: images, in: size)
    #expect(slots.map(\.tiles.count) == tiles)
    // Rounding may put an edge a hair outside.
    let space = CGRect(origin: .zero, size: size).insetBy(dx: -1e-6, dy: -1e-6)
    for slot in slots {
        #expect(space.contains(slot.frame))
        for tile in slot.tiles { #expect(slot.frame.insetBy(dx: -1e-6, dy: -1e-6).contains(tile) && tile.width > 0 && tile.height > 0) }
    }
    for (slot, next) in zip(slots, slots.dropFirst()) {
        let sameRow = slot.frame.minY == next.frame.minY
        #expect(sameRow ? next.frame.minX >= slot.frame.maxX : next.frame.minY >= slot.frame.maxY && next.frame.minX < slot.frame.minX)
    }
    #expect(Set(slots.map(\.frame.minY)).count == (images <= 6 ? 1 : images == 300 ? 12 : 3))
}

/// The design's drawing for three images in a window of 1200 x 800: slots of 300 x 225, 336 apart, the middle one
/// mirrored, 114 from the window's left edge, which is 90 from the space's.
@Test("Three images get the slots and the tiles of the design")
func mosaicSlotsForThreeImages() throws {
    let slots = Mosaic.slots(for: 3, in: CGSize(width: 1152, height: 431))
    try #require(slots.count == 3)
    #expect(slots.map { rounded($0.frame) } == [90, 426, 762].map { CGRect(x: $0, y: 206, width: 300, height: 225) })
    let tiles = [
        CGRect(x: 0, y: 0, width: 115.5, height: 110.25), CGRect(x: 0, y: 114.75, width: 115.5, height: 110.25),
        CGRect(x: 120, y: 0, width: 81, height: 139.5), CGRect(x: 120, y: 144, width: 81, height: 81),
        CGRect(x: 205.5, y: 0, width: 94.5, height: 85.5), CGRect(x: 205.5, y: 90, width: 94.5, height: 135),
    ]
    let mirrored = zip(tiles, [184.5, 184.5, 99, 99, 0, 0]).map { CGRect(x: $1, y: $0.minY, width: $0.width, height: $0.height) }
    for (slot, expected) in zip(slots, [tiles, mirrored, tiles]) {
        #expect(slot.tiles.map { rounded($0.offsetBy(dx: -slot.frame.minX, dy: -slot.frame.minY)) } == expected)
    }
}

/// `rect` to a millionth of a point, past what arithmetic in doubles leaves.
private func rounded(_ rect: CGRect) -> CGRect {
    func round(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
    return CGRect(x: round(rect.minX), y: round(rect.minY), width: round(rect.width), height: round(rect.height))
}
