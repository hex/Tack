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

/// The values come from the page the entrances were chosen on, at four decimals: the tile's centre, size, radius and opacity, and
/// how far apart tiles join.
@Test("Each entrance has the tiles where the page it was chosen on has them", arguments: [
    (.drop, 0.1, 4, [0.5, 0.5, 0.11, 0.11, 0.0539, 0.6836], 0.045),
    (.drop, 0.3, 12, [0.7, 0.2417, 0.207, 0.1468, 0.0469, 1], 0.0385),
    (.pour, 0.1, 4, [0.4031, -0.0653, 0.0424, 0.1193, 0.05, 0.0932], 0.034),
    (.pour, 0.3, 12, [0.7827, 0.0388, 0.2685, 0.2362, 0.0413, 1], 0.034),
    (.melt, 0.1, 4, [0.3882, 0.6215, 0.1561, 0.2649, 0.0294, 0.5], 0.03),
    (.melt, 0.3, 12, [0.7891, 0.1268, 0.451, 0.2745, 0.0294, 1], 0.0283),
    (.eddy, 0.1, 4, [0.4769, 0.7624, 0.1671, 0.2043, 0.0636, 0.9934], 0.041),
    (.eddy, 0.3, 12, [0.7474, 0.1097, 0.3607, 0.2154, 0.0386, 1], 0.0314),
    (.ribbon, 0.1, 4, [0.3956, 0.4779, 0.1241, 0.1325, 0.0618, 0.9934], 0.036),
    (.ribbon, 0.3, 12, [0.7943, 0.1526, 0.4018, 0.1973, 0.0377, 1], 0.0209),
    (.confluence, 0.1, 4, [0.3048, 0.5402, 0.1607, 0.2584, 0.0651, 0.9934], 0.039),
    (.confluence, 0.3, 12, [0.7642, 0.186, 0.3936, 0.25, 0.0397, 1], 0.0329),
] as [(MosaicEntrance, Double, Int, [Double], Double)])
func entrancesFollowThePage(entrance: MosaicEntrance, seconds: Double, tile: Int, values: [Double], join: Double) {
    let shown = entrance.tile(at: seconds, of: Mosaic.tiles[tile])
    let found: [Double] = [shown.center.x, shown.center.y, shown.size.width, shown.size.height, shown.radius, shown.opacity]
    for (found, value) in zip(found, values) { #expect(abs(found - value) < 1e-4) }
    #expect(abs(entrance.join(at: seconds) - join) < 1e-4)
}

/// Layers take over there. A thousandth of the icon is 0.3 pt on the blank board.
@Test("Each entrance ends with every tile in its place and none joined to another", arguments: MosaicEntrance.allCases)
func entrancesEndOnTheTiles(entrance: MosaicEntrance) {
    let last = entrance.duration - 0.001
    #expect(entrance.duration <= 1.35)
    #expect(entrance.join(at: last) == 0)
    for tile in Mosaic.tiles {
        let shown = entrance.tile(at: last, of: tile)
        let found: [Double] = [shown.center.x, shown.center.y, shown.size.width, shown.size.height, shown.radius, shown.opacity]
        let place: [Double] = [tile.midX, tile.midY, tile.width, tile.height, 20.0 / 680, 1]
        for (found, value) in zip(found, place) {
            #expect(abs(found - value) < 0.001)
        }
    }
}

@Test("An entrance is any of the six, and never the one before")
func entrancesDoNotRepeat() {
    var generator = SystemRandomNumberGenerator()
    var last: MosaicEntrance?
    var seen: Set<MosaicEntrance> = []
    for _ in 0..<500 {
        let next = MosaicEntrance.next(after: last, using: &generator)
        #expect(next != last)
        seen.insert(next)
        last = next
    }
    #expect(seen.count == 6)
}

/// `rect` to a millionth of a point, past what arithmetic in doubles leaves.
private func rounded(_ rect: CGRect) -> CGRect {
    func round(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
    return CGRect(x: round(rect.minX), y: round(rect.minY), width: round(rect.width), height: round(rect.height))
}
